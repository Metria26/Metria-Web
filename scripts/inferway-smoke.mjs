const BASE_URL = (process.env.INFERWAY_BASE_URL ?? "https://api.inferway.ai/v1").replace(
  /\/+$/,
  "",
);
const MODEL_ID = process.argv[2] ?? process.env.INFERWAY_MODEL ?? "qwen/qwen4-35b-a3b-uncensored";
const apiKey = process.env.INFERWAY_API_KEY;

if (!apiKey) {
  console.error("INFERWAY_API_KEY is not set. Set it in your shell or .env (never commit it).");
  process.exit(1);
}

const RETRYABLE_STATUS = new Set([408, 409, 425, 429, 500, 502, 503, 504]);
const MAX_RETRIES = 2;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function extractError(status, text) {
  let code;
  let message;
  try {
    const parsed = JSON.parse(text);
    const err = parsed?.error;
    if (err && typeof err === "object") {
      code = err.code ?? err.type ?? err.status ?? err.error_code;
      message = err.message;
    } else if (typeof err === "string") {
      message = err;
      code = parsed?.code;
    } else {
      code = parsed?.code;
      message = parsed?.message ?? parsed?.detail;
    }
  } catch {
    message = text.trim().slice(0, 300) || undefined;
  }
  return { status, code, message };
}

function formatFailure({ status, code, message, raw }) {
  const parts = [
    status == null ? "HTTP status unavailable" : `HTTP ${status}`,
    `error code: ${code ?? "unknown"}`,
  ];
  if (message) parts.push(`message: ${message}`);
  if (!code && !message && raw) parts.push(`body: ${raw.slice(0, 300)}`);
  return `Request failed: ${parts.join("; ")}`;
}

async function withRetry(label, fn) {
  for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
    try {
      return await fn();
    } catch (err) {
      const retryable = err?.retryable ?? true;
      if (attempt === MAX_RETRIES || !retryable) throw err;
      console.error(`\n${label} failed (attempt ${attempt + 1}/${MAX_RETRIES + 1}); retrying...`);
      await sleep(500 * (attempt + 1));
    }
  }
}

async function fetchModel() {
  const res = await fetch(`${BASE_URL}/models`, {
    headers: {
      Authorization: `Bearer ${apiKey}`,
      Accept: "application/json",
    },
  });
  if (!res.ok) {
    const text = await res.text();
    const err = extractError(res.status, text);
    throw Object.assign(new Error(formatFailure(err)), {
      status: res.status,
      code: err.code,
      retryable: RETRYABLE_STATUS.has(res.status),
    });
  }
  const payload = await res.json();
  const models = Array.isArray(payload)
    ? payload
    : Array.isArray(payload?.data)
      ? payload.data
      : Array.isArray(payload?.models)
        ? payload.models
        : [];
  const model = models.find((item) => item?.id === MODEL_ID);
  if (!model) {
    const ids = models.map((item) => item?.id).filter(Boolean);
    throw Object.assign(
      new Error(`Model "${MODEL_ID}" not found. Available ids:\n${ids.join("\n")}`),
      {
        retryable: false,
      },
    );
  }
  return model;
}

async function streamChat(model) {
  const contextLength = Number(model.context_length);
  const maxOutputLength = Number.isFinite(Number(model.max_output_length))
    ? Number(model.max_output_length)
    : Infinity;
  if (!Number.isFinite(contextLength) || contextLength <= 0) {
    throw Object.assign(
      new Error(`Model ${MODEL_ID} has no usable context_length in /models response.`),
      {
        retryable: false,
      },
    );
  }

  const prompt = "Reply with exactly: Inferway streaming works.";
  const promptUpperBound = Buffer.byteLength(prompt, "utf8");
  const availableForOutput = contextLength - promptUpperBound;
  const maxTokens = Math.min(64, maxOutputLength, availableForOutput);
  if (!Number.isInteger(maxTokens) || maxTokens <= 0) {
    throw Object.assign(
      new Error(`Model ${MODEL_ID} context_length is too small for this smoke test.`),
      {
        retryable: false,
      },
    );
  }

  console.log(`Model: ${model.id}`);
  console.log(`context_length: ${contextLength}`);
  console.log(
    `max_output_length: ${Number.isFinite(maxOutputLength) ? maxOutputLength : "unreported"}`,
  );
  console.log(`max_tokens: ${maxTokens}`);

  const res = await fetch(`${BASE_URL}/chat/completions`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
      Accept: "text/event-stream",
    },
    body: JSON.stringify({
      model: MODEL_ID,
      messages: [{ role: "user", content: prompt }],
      stream: true,
      max_tokens: maxTokens,
      temperature: 0,
    }),
  });

  if (!res.ok) {
    const text = await res.text();
    const err = extractError(res.status, text);
    throw Object.assign(new Error(formatFailure(err)), {
      status: res.status,
      code: err.code,
      retryable: RETRYABLE_STATUS.has(res.status),
    });
  }
  if (!res.body) {
    throw Object.assign(new Error("Request failed: response body is empty."), { retryable: false });
  }

  process.stdout.write("Streaming: ");
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let chunkCount = 0;
  let receivedDone = false;
  let streamError = null;

  while (!streamError) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let newlineIndex;
    while ((newlineIndex = buffer.indexOf("\n")) !== -1) {
      const line = buffer.slice(0, newlineIndex).replace(/\r$/, "");
      buffer = buffer.slice(newlineIndex + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (!data) continue;
      if (data === "[DONE]") {
        receivedDone = true;
        continue;
      }
      let parsed;
      try {
        parsed = JSON.parse(data);
      } catch {
        continue;
      }
      if (parsed?.error) {
        const code = parsed.error.code ?? parsed.error.type ?? parsed.code;
        const message = parsed.error.message ?? parsed.message;
        streamError = Object.assign(
          new Error(
            `Request failed during stream: HTTP ${res.status}; error code: ${code ?? "unknown"}${message ? `; message: ${message}` : ""}`,
          ),
          { status: res.status, code, retryable: true },
        );
        break;
      }
      const choice = parsed?.choices?.[0];
      const delta = choice?.delta ?? choice?.message;
      const token = delta?.content ?? delta?.reasoning_content ?? delta?.reasoning ?? "";
      if (token) {
        process.stdout.write(token);
        chunkCount++;
      }
    }
  }

  process.stdout.write("\n");
  if (streamError) {
    await reader.cancel().catch(() => {});
    throw streamError;
  }
  if (!receivedDone && chunkCount === 0) {
    throw Object.assign(
      new Error(
        `Request failed: stream ended without data (HTTP ${res.status}, content-type: ${res.headers.get("content-type") ?? "unknown"}).`,
      ),
      { status: res.status, retryable: false },
    );
  }
  console.log(`Stream complete: ${chunkCount} token chunk(s) received.`);
}

try {
  const model = await withRetry("Model lookup", fetchModel);
  await withRetry("Chat completion", () => streamChat(model));
} catch (err) {
  console.error(err?.message ?? String(err));
  process.exit(1);
}
