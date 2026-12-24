import { checkPhoto, countdown, DEFAULT_MODEL, GEMINI_URL, geminiRequest, readReply, REASONS, repeatsField } from '../../../../supabase/functions/_shared/gemini';

// Gemini is always made up here. No test sends anything to Google.

const clear = { face: false, screen: false, name: false, xray: false, patient_document: false, can_assess: true };
const reply = (answer: unknown, more: object = {}) => ({
  candidates: [
    { finishReason: 'STOP', content: { parts: [{ text: typeof answer === 'string' ? answer : JSON.stringify(answer) }] }, ...more },
  ],
});
const answering = (body: unknown, status = 200) =>
  jest.fn(async () => ({ ok: status === 200, status, text: async () => (typeof body === 'string' ? body : JSON.stringify(body)), body: null }) as unknown as Response);

it('uses the model named in Google’s documentation', () => {
  expect(DEFAULT_MODEL).toBe('gemini-3.5-flash-lite');
});

it('passes a photo only on a clear, complete answer', () => {
  expect(readReply(reply(clear))).toEqual({ result: 'safe', reasons: [] });
});

it('accepts the usual extra details around an answer', () => {
  const usual = reply(clear, {
    index: 0,
    safetyRatings: [{ category: 'HARM_CATEGORY_HARASSMENT', probability: 'NEGLIGIBLE' }],
    content: { role: 'model', parts: [{ text: JSON.stringify(clear) }] },
  });
  expect(readReply({ ...usual, usageMetadata: {}, modelVersion: 'x', responseId: 'y' })).toEqual({ result: 'safe', reasons: [] });
});

it('ignores its private thoughts', () => {
  const parts = [{ text: 'Is that "a face": no', thought: true }, { text: JSON.stringify(clear), thoughtSignature: 'x' }];
  expect(readReply(reply(clear, { content: { parts } }))).toEqual({ result: 'safe', reasons: [] });
});

it.each(REASONS)('fails a photo that shows a %s', (reason) => {
  expect(readReply(reply({ ...clear, [reason]: true }))).toEqual({ result: 'unsafe', reasons: [reason] });
});

it('lists every reason, even if the photo was hard to assess', () => {
  expect(readReply(reply({ ...clear, face: true, xray: true, can_assess: false }))).toEqual({ result: 'unsafe', reasons: ['face', 'xray'] });
});

it.each<[string, unknown]>([
  ['nothing', undefined],
  ['no candidates', {}],
  ['two candidates', { candidates: [reply(clear).candidates[0], reply(clear).candidates[0]] }],
  ['a refused prompt', { ...reply(clear), promptFeedback: { blockReason: 'SAFETY' } }],
  ['an answer cut short', reply(clear, { finishReason: 'MAX_TOKENS' })],
  ['an answer stopped by a filter', reply(clear, { finishReason: 'PROHIBITED_CONTENT' })],
  ['no finish reason', reply(clear, { finishReason: undefined })],
  ['no text', reply(clear, { content: { parts: [] } })],
  ['only thoughts', reply(clear, { content: { parts: [{ text: JSON.stringify(clear), thought: true }] } })],
  ['words instead of data', reply('This photo is safe.')],
  ['a list', reply([clear])],
  ['a missing field', reply({ ...clear, face: undefined })],
  ['a field of the wrong type', reply({ ...clear, face: 'false' })],
  ['an extra field', reply({ ...clear, note: 'fine' })],
  ['two different answers for one field', reply(JSON.stringify(clear).replace('{', '{"face":true,'))],
  ['the same field twice', reply(JSON.stringify(clear).replace('{', '{"face":false,'))],
  ['a repeated field in disguise', reply(JSON.stringify(clear).replace('{', '{"f\\u0061ce":true,'))],
  ['a part it does not understand', reply(clear, { content: { parts: [{ text: JSON.stringify(clear) }, { image: 'x' }] } })],
  ['a part that is not an object', reply(clear, { content: { parts: [{ text: JSON.stringify(clear) }, null] } })],
  ['a part that is also something else', reply(clear, { content: { parts: [{ text: JSON.stringify(clear), functionCall: {} }] } })],
  ['a thought marker that is not a yes or no', reply(clear, { content: { parts: [{ text: JSON.stringify(clear), thought: 'true' }] } })],
  ['an error beside an answer', { ...reply(clear), error: { code: 503 } }],
  ['a rating that says blocked', reply(clear, { safetyRatings: [{ category: 'x', blocked: true }] })],
  ['ratings it cannot read', reply(clear, { safetyRatings: { blocked: true } })],
  ['feedback it cannot read', { ...reply(clear), promptFeedback: [{ blockReason: 'SAFETY' }] }],
  ['a refusal in words only', { ...reply(clear), promptFeedback: { blockReasonMessage: 'Prompt was blocked for safety' } }],
  ['a message about why it stopped', reply(clear, { finishMessage: 'Response blocked for safety' })],
  ['a rating with no clear decision', reply(clear, { safetyRatings: [{ blocked: null }] })],
  ['a field it does not know', { ...reply(clear), warning: 'x' }],
  ['a candidate field it does not know', reply(clear, { blocked: true })],
  ['a content field it does not know', reply(clear, { content: { role: 'model', refusal: 'x', parts: [{ text: JSON.stringify(clear) }] } })],
  ['someone else’s words', reply(clear, { content: { role: 'user', parts: [{ text: JSON.stringify(clear) }] } })],
  ['a signature of the wrong type', reply(clear, { content: { parts: [{ text: JSON.stringify(clear), thoughtSignature: { face: true } }] } })],
  ['a photo it could not assess', reply({ ...clear, can_assess: false })],
])('never passes a photo on %s', (_name, body) => {
  expect(readReply(body)).toMatchObject({ result: 'error', reasons: [] });
});

const rating = { category: 'HARM_CATEGORY_HARASSMENT', probability: 'NEGLIGIBLE' };
it.each<[string, object]>([
  ['a rating with a block reason', { safetyRatings: [{ blockReason: 'SAFETY' }] }],
  ['a full rating with a block reason as well', { safetyRatings: [{ ...rating, blockReason: 'SAFETY' }] }],
  ['a rating with a message', { safetyRatings: [{ ...rating, blocked: false, blockReasonMessage: 'Prompt blocked' }] }],
  ['an empty rating', { safetyRatings: [{}] }],
  ['a rating with no category', { safetyRatings: [{ probability: 'LOW' }] }],
  ['a rating with no probability', { safetyRatings: [{ category: rating.category }] }],
  ['a rating of the wrong type', { safetyRatings: [{ ...rating, probability: 1 }] }],
  ['a high rating', { safetyRatings: [{ ...rating, probability: 'HIGH' }] }],
  ['a severe rating', { safetyRatings: [{ ...rating, severity: 'HARM_SEVERITY_HIGH' }] }],
  ['a score that contradicts its rating', { safetyRatings: [{ ...rating, probabilityScore: 1 }] }],
  ['an impossible score', { safetyRatings: [{ ...rating, probabilityScore: -2 }] }],
  ['a severity score', { safetyRatings: [{ ...rating, severityScore: 42 }] }],
  ['a score that is not a number', { safetyRatings: [{ ...rating, probabilityScore: { blocked: true } }] }],
  ['a rating that is blocked', { safetyRatings: [{ ...rating, blocked: true }] }],
  ['a rating that says neither', { safetyRatings: [{ ...rating, blocked: null }] }],
  ['two ratings for one category', { safetyRatings: [rating, { ...rating, probability: 'LOW' }] }],
  ['a rating that is a list', { safetyRatings: [[]] }],
])('never passes a photo with %s, on the answer or the prompt', async (_name, extra) => {
  for (const body of [reply(clear, extra), { ...reply(clear), promptFeedback: extra }]) {
    await expect(checkPhoto('p', { key: 'k', fetcher: answering(body) })).resolves.toEqual({ result: 'error', reasons: [], code: 'bad_reply' });
  }
});

it.each<[string, object]>([
  ['usage that says blocked', { usageMetadata: { blockReason: 'SAFETY' } }],
  ['usage with words for a number', { usageMetadata: { totalTokenCount: 'blocked' } }],
  ['usage details that say more', { usageMetadata: { promptTokensDetails: [{ modality: 'TEXT', blocked: true }] } }],
  ['a version that is not a name', { modelVersion: 'Blocked for safety' }],
  ['a version that is an object', { modelVersion: { blocked: true } }],
  ['an ID that is an object', { responseId: { blocked: true } }],
  ['a status message', { modelStatus: { message: 'unavailable' } }],
])('never passes a photo with %s', async (_name, extra) => {
  await expect(checkPhoto('p', { key: 'k', fetcher: answering({ ...reply(clear), ...extra }) })).resolves.toMatchObject({ result: 'error' });
});

it('passes the replies Google really sends', async () => {
  // The shape of real replies on 24 December 2026, and of one with ratings.
  const text = JSON.stringify(clear);
  const real = {
    candidates: [{ content: { parts: [{ text, thoughtSignature: 'x' }], role: 'model' }, finishReason: 'STOP', index: 0 }],
    usageMetadata: {
      promptTokenCount: 1429, candidatesTokenCount: 35, totalTokenCount: 1464, thoughtsTokenCount: 5,
      promptTokensDetails: [{ modality: 'TEXT', tokenCount: 365 }, { modality: 'IMAGE', tokenCount: 1064 }], serviceTier: 'standard',
    },
    modelVersion: 'gemini-3.5-flash-lite',
    responseId: 'aB3_-xyz',
  };
  const rated = reply(clear, { safetyRatings: [rating, { category: 'HARM_CATEGORY_DANGEROUS_CONTENT', probability: 'LOW', blocked: false }] });
  for (const body of [real, rated]) {
    await expect(checkPhoto('p', { key: 'k', fetcher: answering(body) })).resolves.toEqual({ result: 'safe', reasons: [] });
  }
});

describe('sending only while it is allowed', () => {
  const real = { now: Date.now, steady: performance.now.bind(performance) };
  let wall = 0;
  let steady = 0;
  beforeEach(() => {
    wall = 0;
    steady = 0;
    Date.now = () => real.now() + wall;
    performance.now = () => real.steady() + steady;
  });
  afterEach(() => {
    Date.now = real.now;
    performance.now = real.steady;
    jest.restoreAllMocks();
  });

  it('is ready to send before it asks, and asks once', async () => {
    const order: string[] = [];
    const fetcher = jest.fn(async () => { order.push('sent'); throw new Error('stop'); });
    const stringify = jest.spyOn(JSON, 'stringify').mockImplementationOnce(() => { order.push('ready'); return '{}'; });
    await checkPhoto('p', { key: 'k', fetcher, mayStart: async () => { order.push('asked'); return countdown(5000); } });
    stringify.mockRestore();
    expect(order).toEqual(['ready', 'asked', 'sent']);
  });

  it('sends nothing when told not to, or without enough time', async () => {
    const fetcher = answering(reply(clear));
    await expect(checkPhoto('p', { key: 'k', fetcher, mayStart: async () => null })).resolves.toMatchObject({ code: 'not_sent' });
    await expect(checkPhoto('p', { key: 'k', fetcher, mayStart: async () => countdown(499) })).resolves.toMatchObject({ code: 'not_sent' });
    expect(fetcher).not.toHaveBeenCalled();
  });

  it.each(['wall', 'steady'])('sends nothing if the worker was paused after the go-ahead (%s clock)', async (clock) => {
    const fetcher = answering(reply(clear));
    const mayStart = async () => {
      const left = countdown(600);
      if (clock === 'wall') wall += 1800;
      else steady += 1800;
      return left;
    };
    await expect(checkPhoto('p', { key: 'k', fetcher, mayStart })).resolves.toMatchObject({ code: 'not_sent' });
    expect(fetcher).not.toHaveBeenCalled();
  });

  it('sends nothing if the worker was paused while setting its timer', async () => {
    const fetcher = answering(reply(clear));
    const timeout = AbortSignal.timeout.bind(AbortSignal);
    jest.spyOn(AbortSignal, 'timeout').mockImplementation((ms) => {
      wall += 1800;
      return timeout(ms);
    });
    await expect(checkPhoto('p', { key: 'k', fetcher, mayStart: async () => countdown(600) })).resolves.toMatchObject({ code: 'not_sent' });
    expect(fetcher).not.toHaveBeenCalled();
  });

  it('gives the request no more than the time left', async () => {
    const timeout = jest.spyOn(AbortSignal, 'timeout');
    await checkPhoto('p', { key: 'k', fetcher: answering(reply(clear)), mayStart: async () => { const left = countdown(6000); wall += 2000; return left; } });
    expect(timeout.mock.calls[0]?.[0]).toBeLessThanOrEqual(4000);
    expect(timeout.mock.calls[0]?.[0]).toBeGreaterThan(3500);
  });
});

it('sends the photo and the fixed prompt to Google, and nothing about the member', async () => {
  const fetcher = answering(reply(clear));
  await expect(checkPhoto('cGhvdG8=', { key: 'k', fetcher })).resolves.toEqual({ result: 'safe', reasons: [] });
  const [url, init] = fetcher.mock.calls[0] as unknown as [string, RequestInit];
  expect(url).toBe(`${GEMINI_URL}/v1beta/models/gemini-3.5-flash-lite:generateContent`);
  expect(url).not.toContain('key=');
  expect(init.headers).toEqual({ 'Content-Type': 'application/json', 'x-goog-api-key': 'k' });
  expect(JSON.parse(init.body as string)).toEqual(geminiRequest('cGhvdG8='));
});

it('uses another model when told to', async () => {
  const fetcher = answering(reply(clear));
  await checkPhoto('p', { key: 'k', model: 'gemini-next', fetcher });
  expect((fetcher.mock.calls[0] as unknown[])[0]).toContain('/models/gemini-next:generateContent');
});

it('without a key, asks nobody and leaves the photo unchecked', async () => {
  const fetcher = answering(reply(clear));
  await expect(checkPhoto('p', { key: undefined, fetcher })).resolves.toMatchObject({ result: 'error', code: 'no_key' });
  await expect(checkPhoto('p', { key: '', fetcher })).resolves.toMatchObject({ result: 'error', code: 'no_key' });
  expect(fetcher).not.toHaveBeenCalled();
});

it('leaves the photo unchecked when Google refuses, fails or takes too long', async () => {
  await expect(checkPhoto('p', { key: 'k', fetcher: answering(reply(clear), 429) })).resolves.toMatchObject({ result: 'error', code: '429' });
  const broken = jest.fn().mockRejectedValue(new Error('the key is k'));
  await expect(checkPhoto('p', { key: 'k', fetcher: broken })).resolves.toEqual({ result: 'error', reasons: [], code: 'no_answer' });
  const slow = jest.fn((_url: unknown, init?: RequestInit) => new Promise<Response>((_, reject) => {
    const poll = setInterval(() => {
      if (init?.signal?.aborted) {
        clearInterval(poll);
        reject(new Error('aborted'));
      }
    }, 5);
  }));
  await expect(checkPhoto('p', { key: 'k', fetcher: slow as unknown as typeof fetch, mayStart: async () => countdown(520) })).resolves.toMatchObject({ code: 'no_answer' });
});

it('never passes a photo on a reply that contradicts itself before it is read', async () => {
  const text = (answer: object) => `"text":${JSON.stringify(JSON.stringify(answer))}`;
  const ask = (raw: string) => checkPhoto('p', { key: 'k', fetcher: answering(raw) });
  const one = JSON.stringify(reply(clear));
  await expect(ask(one)).resolves.toEqual({ result: 'safe', reasons: [] });
  const twoTexts = one.replace(text(clear), `${text({ ...clear, face: true })},${text(clear)}`);
  expect(twoTexts).not.toBe(one);
  await expect(ask(twoTexts)).resolves.toEqual({ result: 'error', reasons: [], code: 'bad_reply' });
  await expect(ask(one.replace('{', '{"candidates":[],'))).resolves.toMatchObject({ result: 'error' });
  await expect(ask('<html>')).resolves.toMatchObject({ result: 'error', code: 'no_answer' });
});

it('finds repeated fields and nothing else', () => {
  expect(repeatsField('{"a":{"b":1},"c":[{"b":1},{"b":"a:, \\"b\\":"}],"b":2}')).toBe(false);
  expect(repeatsField('{"a":[{"b":1,"b":1}]}')).toBe(true);
  expect(repeatsField('{"a":1,"\\u0061":2}')).toBe(true);
});
