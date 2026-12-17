// Phone → dev pipeline: Telegram text or voice message → orchestrator run.
// Pure logic with injected side effects, so the whole chat flow is unit-tested without Telegram.
//
// Guarantees:
//   * Only allow-listed chat ids may start or approve runs (T2 from the eng review).
//   * One run at a time (T3): extra requests queue and get their position back.
//   * Voice notes are transcribed and the transcript is echoed before any tokens are spent on dev work.
import type { RequestSource, RunState } from '../types.ts';

export interface TgMessage {
  message_id: number;
  chat: { id: number };
  from?: { id: number; username?: string };
  text?: string;
  voice?: { file_id: string; duration: number; mime_type?: string };
}
export interface TgUpdate {
  update_id: number;
  message?: TgMessage;
}

export interface PhoneDeps {
  allowedChats: ReadonlySet<number>;
  send(chatId: number, text: string): Promise<void>;
  /** Downloads a Telegram voice file and returns its transcript. */
  transcribe(fileId: string, mimeType: string): Promise<string>;
  startRun(request: RequestSource): Promise<RunState>;
  approveRun(id: string): Promise<RunState>;
  status(id?: string): Promise<RunState[]>;
  /** Voice notes longer than this are refused (cost guard). */
  maxVoiceSeconds?: number;
}

const HELP = [
  'Silteme dev bot',
  '• Send a feature request or bug report as text or a voice note.',
  '• /status [run-id]: recent runs or one run',
  '• /approve <run-id>: promote a run to prod after its PR is merged',
  'Every request becomes a labeled GitHub issue (phone-triggered) before any code is written.',
].join('\n');

export class PhoneBot {
  private readonly queue: RequestSource[] = [];
  private running: Promise<void> | null = null;
  current: RequestSource | null = null;

  constructor(private readonly d: PhoneDeps) {}

  async handle(update: TgUpdate): Promise<void> {
    const m = update.message;
    if (!m) return;
    const chatId = m.chat.id;
    if (!this.d.allowedChats.has(chatId)) {
      // Never start work for unknown chats; tell them their id so an admin can allow-list it.
      await this.d.send(chatId, `⛔ This chat is not allowed. Chat id: ${chatId}`);
      return;
    }
    if (m.voice) return this.onVoice(chatId, m.voice);
    const text = m.text?.trim();
    if (!text) return;
    if (text.startsWith('/')) return this.onCommand(chatId, text);
    return this.enqueue({ text, source: 'telegram', chatId });
  }

  private async onVoice(chatId: number, voice: NonNullable<TgMessage['voice']>) {
    const max = this.d.maxVoiceSeconds ?? 180;
    if (voice.duration > max) {
      await this.d.send(
        chatId,
        `🎙 Voice note is ${voice.duration}s; the limit is ${max}s. Please shorten it.`,
      );
      return;
    }
    let transcript: string;
    try {
      transcript = (await this.d.transcribe(voice.file_id, voice.mime_type ?? 'audio/ogg')).trim();
    } catch (e) {
      await this.d.send(
        chatId,
        `🎙 Could not transcribe the voice note (${errMsg(e)}). Please send it as text.`,
      );
      return;
    }
    if (!transcript) {
      await this.d.send(chatId, '🎙 The voice note was empty. Please try again.');
      return;
    }
    await this.d.send(chatId, `🎙 Heard: “${transcript}”`);
    return this.enqueue({ text: transcript, source: 'telegram', chatId, voice: true });
  }

  private async onCommand(chatId: number, text: string) {
    const [cmd = '', arg] = text.split(/\s+/, 2);
    switch (cmd.replace(/@.*/, '')) {
      case '/start':
      case '/help':
        await this.d.send(chatId, HELP);
        return;
      case '/status': {
        const runs = (await this.d.status(arg)).slice(0, 5);
        const lines = runs.map(
          (r) =>
            `${r.id} · ${r.status} @ ${r.node}${r.pr ? ` · ${r.pr.url}` : ''} · $${r.usage.usd.toFixed(2)}`,
        );
        const q = this.queue.length ? `\nQueued: ${this.queue.length}` : '';
        await this.d.send(chatId, (lines.join('\n') || 'No runs yet.') + q);
        return;
      }
      case '/approve': {
        if (!arg) {
          await this.d.send(chatId, 'Usage: /approve <run-id>');
          return;
        }
        try {
          const s = await this.d.approveRun(arg);
          await this.d.send(chatId, `Run ${s.id}: ${s.status}`);
        } catch (e) {
          await this.d.send(chatId, `⚠️ ${errMsg(e)}`);
        }
        return;
      }
      default:
        await this.d.send(chatId, `Unknown command. ${HELP}`);
    }
  }

  private async enqueue(req: RequestSource) {
    this.queue.push(req);
    const ahead = this.queue.length - 1 + (this.current ? 1 : 0);
    await this.d.send(
      req.chatId!,
      ahead === 0
        ? '📥 Got it. Validating the request (intake) before any code is written…'
        : `📥 Queued: ${ahead} request(s) ahead of yours.`,
    );
    this.kick();
  }

  private kick() {
    if (this.running) return;
    this.running = this.drain().finally(() => {
      this.running = null;
      if (this.queue.length) this.kick(); // a request that arrived as the loop was finishing
    });
  }

  /** Single-flight: runs requests one by one; progress messages come from the orchestrator's notifier. */
  private async drain() {
    for (let req = this.queue.shift(); req; req = this.queue.shift()) {
      this.current = req;
      try {
        await this.d.startRun(req);
      } catch (e) {
        await this.d.send(req.chatId!, `❌ Run failed to start: ${errMsg(e)}`).catch(() => undefined);
      } finally {
        this.current = null;
      }
    }
  }

  /** Resolves when the queue is empty (tests, graceful shutdown). */
  async idle(): Promise<void> {
    while (this.running) await this.running;
  }
}

export function parseAllowedChats(raw: string | undefined): Set<number> {
  return new Set(
    (raw ?? '')
      .split(',')
      .map((s) => Number(s.trim()))
      .filter((n) => Number.isSafeInteger(n) && n !== 0),
  );
}

function errMsg(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}
