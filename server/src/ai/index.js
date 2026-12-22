// AI provider layer. classify(prompt) returns { text, inputTokens, outputTokens, model }.
// AI_PROVIDER=gemini (default, Google Gemini API) or claude (Anthropic API).
// Tests replace the provider with setProvider() so no real API is called.
const config = require('../config');
const { HttpError } = require('../middleware/errors');

async function postJson(url, headers, body) {
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(60000),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const msg = data?.error?.message || data?.error?.type || `HTTP ${res.status}`;
    throw new HttpError(502, `AI provider error: ${msg}`);
  }
  return data;
}

async function gemini(prompt) {
  if (!config.geminiApiKey) throw new HttpError(503, 'GEMINI_API_KEY is not set');
  const model = config.geminiModel;
  const data = await postJson(
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`,
    { 'x-goog-api-key': config.geminiApiKey },
    {
      contents: [{ role: 'user', parts: [{ text: prompt }] }],
      generationConfig: { temperature: 0.1, responseMimeType: 'application/json' },
    },
  );
  const text = (data.candidates?.[0]?.content?.parts || []).map(p => p.text || '').join('');
  return {
    text,
    inputTokens: data.usageMetadata?.promptTokenCount || 0,
    outputTokens: data.usageMetadata?.candidatesTokenCount || 0,
    model,
  };
}

async function claude(prompt) {
  if (!config.anthropicApiKey) throw new HttpError(503, 'ANTHROPIC_API_KEY is not set');
  const model = config.claudeModel;
  const data = await postJson(
    'https://api.anthropic.com/v1/messages',
    { 'x-api-key': config.anthropicApiKey, 'anthropic-version': '2023-06-01' },
    { model, max_tokens: 1024, messages: [{ role: 'user', content: prompt }] },
  );
  return {
    text: (data.content || []).filter(b => b.type === 'text').map(b => b.text).join(''),
    inputTokens: data.usage?.input_tokens || 0,
    outputTokens: data.usage?.output_tokens || 0,
    model,
  };
}

const PROVIDERS = { gemini, claude };
let override = null;

function classify(prompt) {
  if (override) return override(prompt);
  const fn = PROVIDERS[config.aiProvider];
  if (!fn) throw new HttpError(500, `Unknown AI_PROVIDER "${config.aiProvider}"`);
  return fn(prompt);
}

/** For tests: replace the provider (pass null to restore). */
function setProvider(fn) { override = fn; }

module.exports = { classify, setProvider };
