import { describe, expect, it } from 'vitest';
import { newRun } from '../src/engine.ts';
import { PhoneBot, parseAllowedChats, type PhoneDeps, type TgUpdate } from '../src/phone/handler.ts';
import { geminiTranscriber } from '../src/phone/transcribe.ts';
import type { RequestSource, RunState } from '../src/types.ts';

const ALLOWED = 111;

function setup(over: Partial<PhoneDeps> = {}) {
  const sent: { chatId: number; text: string }[] = [];
  const started: RequestSource[] = [];
  let release: () => void = () => undefined;
  const deps: PhoneDeps = {
    allowedChats: new Set([ALLOWED]),
    send: async (chatId, text) => void sent.push({ chatId, text }),
    transcribe: async () => 'Сатушыға тапсырысқа ескертпе қосуға мүмкіндік бер',
    startRun: async (req) => {
      started.push(req);
      await new Promise<void>((r) => (release = r)); // a run takes a while; tests release it
      return newRun(req);
    },
    approveRun: async (id) => ({ ...newRun({ text: 'x', source: 'telegram' }), id, status: 'done' }),
    status: async () => [],
    ...over,
  };
  return { bot: new PhoneBot(deps), sent, started, release: () => release() };
}

const text = (t: string, chatId = ALLOWED, id = 1): TgUpdate => ({
  update_id: id,
  message: { message_id: id, chat: { id: chatId }, text: t },
});
const tick = () => new Promise((r) => setTimeout(r, 0));

describe('phone bot: access', () => {
  it('ignores chats that are not allow-listed and tells them their id', async () => {
    const { bot, sent, started } = setup();
    await bot.handle(text('add dark mode', 999));
    expect(started).toEqual([]);
    expect(sent).toEqual([{ chatId: 999, text: '⛔ This chat is not allowed. Chat id: 999' }]);
  });

  it('parses the allow-list from env, skipping junk', () => {
    expect([...parseAllowedChats(' 123, -1001234567890 ,abc,,0')]).toEqual([123, -1001234567890]);
    expect(parseAllowedChats(undefined).size).toBe(0);
  });
});

describe('phone bot: requests', () => {
  it('starts a telegram-sourced run for a text message', async () => {
    const { bot, sent, started, release } = setup();
    await bot.handle(text('Let sellers add a note to an order'));
    await tick();
    expect(started).toEqual([
      { text: 'Let sellers add a note to an order', source: 'telegram', chatId: ALLOWED },
    ]);
    expect(sent[0]?.text).toMatch(/Validating the request/);
    release();
    await bot.idle();
  });

  it('runs one request at a time and reports the queue position', async () => {
    const { bot, sent, started, release } = setup();
    await bot.handle(text('first', ALLOWED, 1));
    await tick();
    await bot.handle(text('second', ALLOWED, 2));
    expect(started.map((r) => r.text)).toEqual(['first']);
    expect(sent.at(-1)?.text).toBe('📥 Queued: 1 request(s) ahead of yours.');
    release();
    await tick();
    await tick();
    expect(started.map((r) => r.text)).toEqual(['first', 'second']);
    release();
    await bot.idle();
  });

  it('transcribes a voice note, echoes it, then runs it as a voice request', async () => {
    const { bot, sent, started, release } = setup();
    await bot.handle({
      update_id: 5,
      message: { message_id: 5, chat: { id: ALLOWED }, voice: { file_id: 'f1', duration: 12 } },
    });
    await tick();
    expect(sent[0]?.text).toBe('🎙 Heard: “Сатушыға тапсырысқа ескертпе қосуға мүмкіндік бер”');
    expect(started[0]).toMatchObject({ source: 'telegram', voice: true, chatId: ALLOWED });
    release();
    await bot.idle();
  });

  it('refuses long voice notes and failed transcriptions without starting a run', async () => {
    const { bot, sent, started } = setup({
      transcribe: async () => {
        throw new Error('503');
      },
    });
    const voice = (duration: number): TgUpdate => ({
      update_id: 6,
      message: { message_id: 6, chat: { id: ALLOWED }, voice: { file_id: 'f', duration } },
    });
    await bot.handle(voice(600));
    await bot.handle(voice(10));
    expect(started).toEqual([]);
    expect(sent.map((s) => s.text)).toEqual([
      '🎙 Voice note is 600s; the limit is 180s. Please shorten it.',
      '🎙 Could not transcribe the voice note (503). Please send it as text.',
    ]);
  });

  it('reports a run that fails to start and keeps serving the queue', async () => {
    const { bot, sent } = setup({
      startRun: async () => {
        throw new Error('gh not logged in');
      },
    });
    await bot.handle(text('x'));
    await bot.idle();
    expect(sent.at(-1)?.text).toBe('❌ Run failed to start: gh not logged in');
  });
});

describe('phone bot: commands', () => {
  it('/approve needs an id and reports the result', async () => {
    const { bot, sent } = setup();
    await bot.handle(text('/approve'));
    await bot.handle(text('/approve run-1'));
    expect(sent.map((s) => s.text)).toEqual(['Usage: /approve <run-id>', 'Run run-1: done']);
  });

  it('/approve surfaces engine errors (e.g. PR not merged yet)', async () => {
    const { bot, sent } = setup({
      approveRun: async () => {
        throw new Error('run run-2 is running, not awaiting approval');
      },
    });
    await bot.handle(text('/approve@silteme_dev_bot run-2'));
    expect(sent[0]?.text).toBe('⚠️ run run-2 is running, not awaiting approval');
  });

  it('/status lists recent runs with PR and cost', async () => {
    const run: RunState = {
      ...newRun({ text: 'x', source: 'telegram' }),
      id: 'run-a',
      status: 'awaiting_approval',
      node: 'deploy_prod',
      pr: { number: 60, url: 'https://github.com/o/r/pull/60' },
      usage: { tokens: 1000, usd: 0.42 },
    };
    const { bot, sent } = setup({ status: async () => [run] });
    await bot.handle(text('/status'));
    expect(sent[0]?.text).toBe(
      'run-a · awaiting_approval @ deploy_prod · https://github.com/o/r/pull/60 · $0.42',
    );
  });
});

describe('gemini transcriber', () => {
  it('downloads the Telegram file and sends it inline to Gemini', async () => {
    const calls: { url: string; body?: string }[] = [];
    const fetchImpl = (async (url: string, init?: RequestInit) => {
      calls.push({ url: String(url), body: init?.body as string | undefined });
      if (String(url).includes('/getFile'))
        return Response.json({ ok: true, result: { file_path: 'voice/file_1.oga' } });
      if (String(url).includes('/file/bot')) return new Response(new Uint8Array([1, 2, 3]));
      return Response.json({ candidates: [{ content: { parts: [{ text: ' Add order notes ' }] } }] });
    }) as typeof fetch;
    const original = globalThis.fetch;
    globalThis.fetch = fetchImpl; // telegramCall uses the global fetch
    try {
      const t = geminiTranscriber({ botToken: 'T', geminiKey: 'K', fetchImpl });
      expect(await t('f1', 'audio/ogg')).toBe('Add order notes');
    } finally {
      globalThis.fetch = original;
    }
    expect(calls.map((c) => c.url)).toEqual([
      'https://api.telegram.org/botT/getFile',
      'https://api.telegram.org/file/botT/voice/file_1.oga',
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent',
    ]);
    expect(JSON.parse(calls[2]!.body!).contents[0].parts[1].inline_data).toEqual({
      mime_type: 'audio/ogg',
      data: 'AQID',
    });
  });
});

describe('phone bot → real graph (scripted agents)', () => {
  it('a phone message becomes a phone-triggered issue, a PR, a dev deploy and a reply with the preview URL', async () => {
    const { advance } = await import('../src/engine.ts');
    const { fakePorts } = await import('../src/fakes.ts');
    const { MemoryStore } = await import('../src/store.ts');
    const ports = fakePorts();
    const store = new MemoryStore();
    const sent: string[] = [];
    let final: RunState | undefined;
    const bot = new PhoneBot({
      allowedChats: new Set([ALLOWED]),
      send: async (_c, t) => void sent.push(t),
      transcribe: async () => '',
      startRun: async (req) => (final = await advance(newRun(req), ports, store)),
      approveRun: async () => {
        throw new Error('unused');
      },
      status: async () => [],
    });
    await bot.handle(text('Let sellers add a note to an order'));
    await bot.idle();
    expect(final?.status).toBe('awaiting_approval');
    expect(ports.github.issues[0]?.labels).toContain('phone-triggered');
    expect(ports.github.prs[0]?.body).toContain('Closes #');
    expect(ports.github.dispatches[0]?.workflow).toBe('deploy-dev.yml');
    expect(ports.notify.sent.at(-1)).toMatch(
      /Ready on dev: https:\/\/dev\.silteme\.kz[\s\S]*Approve prod: \/approve run-/,
    );
  });
});
