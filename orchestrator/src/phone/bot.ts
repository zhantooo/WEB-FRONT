#!/usr/bin/env tsx
// Telegram long-polling entry point for the phone → dev pipeline.
//   TELEGRAM_DEV_BOT_TOKEN=... ORCH_ALLOWED_CHAT_IDS=123,456 GEMINI_API_KEY=... pnpm --filter @silteme/orchestrator bot
// Runs on a machine that has `claude` and `gh` logged in (the same host as `orch run`).
import { telegramCall } from '../adapters.ts';
import { approve } from '../engine.ts';
import { realPorts, startRun, storeFor } from '../cli.ts';
import { PhoneBot, parseAllowedChats, type TgUpdate } from './handler.ts';
import { geminiTranscriber } from './transcribe.ts';

const token = process.env.TELEGRAM_DEV_BOT_TOKEN;
if (!token) throw new Error('TELEGRAM_DEV_BOT_TOKEN is required');
const allowedChats = parseAllowedChats(process.env.ORCH_ALLOWED_CHAT_IDS);
if (allowedChats.size === 0) throw new Error('ORCH_ALLOWED_CHAT_IDS must list at least one chat id');
const dryRun = process.argv.includes('--dry-run');
const store = storeFor(dryRun);

const bot = new PhoneBot({
  allowedChats,
  send: async (chatId, text) => {
    await telegramCall(token, 'sendMessage', { chat_id: chatId, text, disable_web_page_preview: true });
  },
  transcribe: process.env.GEMINI_API_KEY
    ? geminiTranscriber({ botToken: token, geminiKey: process.env.GEMINI_API_KEY })
    : async () => {
        throw new Error('GEMINI_API_KEY is not set');
      },
  startRun: (request) => startRun(request, { dryRun }),
  approveRun: async (id) => {
    const s = await store.load(id);
    if (!s) throw new Error(`unknown run ${id}`);
    return approve(s, realPorts(), store);
  },
  status: async (id) => {
    if (id) {
      const s = await store.load(id);
      return s ? [s] : [];
    }
    return (await store.list()).reverse();
  },
});

let offset = 0;
let stopping = false;
for (const sig of ['SIGINT', 'SIGTERM'] as const) {
  process.on(sig, () => {
    stopping = true;
  });
}

console.warn(JSON.stringify({ msg: 'phone bot started', chats: allowedChats.size, dryRun }));
while (!stopping) {
  try {
    const updates = (await telegramCall(token, 'getUpdates', {
      offset,
      timeout: 30,
      allowed_updates: ['message'],
    })) as TgUpdate[];
    for (const u of updates) {
      offset = u.update_id + 1; // acknowledge first: a crashing update is never replayed forever
      await bot
        .handle(u)
        .catch((e: unknown) => console.error(JSON.stringify({ msg: 'update failed', err: String(e) })));
    }
  } catch (e) {
    console.error(JSON.stringify({ msg: 'poll failed', err: String(e) }));
    await new Promise((r) => setTimeout(r, 3_000));
  }
}
await bot.idle();
