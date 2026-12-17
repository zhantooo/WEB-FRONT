// Speech-to-text for Telegram voice notes with Gemini (audio in, text out). Handles Kazakh, Russian and English.
import { telegramCall } from '../adapters.ts';

const PROMPT =
  'Transcribe this voice note verbatim in its original language (Kazakh, Russian or English, possibly mixed). ' +
  'It is a feature request or bug report for a web app. Return only the transcript text.';

interface TranscribeConfig {
  botToken: string;
  geminiKey: string;
  model?: string;
  fetchImpl?: typeof fetch;
}

export function geminiTranscriber(cfg: TranscribeConfig) {
  const f = cfg.fetchImpl ?? fetch;
  return async (fileId: string, mimeType: string): Promise<string> => {
    const file = (await telegramCall(cfg.botToken, 'getFile', { file_id: fileId })) as { file_path?: string };
    if (!file.file_path) throw new Error('telegram returned no file path');
    const audio = await f(`https://api.telegram.org/file/bot${cfg.botToken}/${file.file_path}`, {
      signal: AbortSignal.timeout(15_000),
    });
    if (!audio.ok) throw new Error(`voice download failed: ${audio.status}`);
    const b64 = Buffer.from(await audio.arrayBuffer()).toString('base64');

    const model = cfg.model ?? 'gemini-2.0-flash';
    const res = await f(`https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-goog-api-key': cfg.geminiKey },
      body: JSON.stringify({
        contents: [{ parts: [{ text: PROMPT }, { inline_data: { mime_type: mimeType, data: b64 } }] }],
        generationConfig: { temperature: 0 },
      }),
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) throw new Error(`speech-to-text failed: ${res.status}`);
    const json = (await res.json()) as { candidates?: { content?: { parts?: { text?: string }[] } }[] };
    return (json.candidates?.[0]?.content?.parts ?? [])
      .map((p) => p.text ?? '')
      .join('')
      .trim();
  };
}
