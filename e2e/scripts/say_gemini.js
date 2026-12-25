// Tells the made-up Gemini (e2e/fake-gemini.mjs) what to say about the next photo. SPOTTED: a
// comma-separated list such as "screen", or empty for a photo that passes.
const answer = {};
SPOTTED.split(',').forEach((name) => {
  if (name) answer[name] = true;
});
const said = http.post('http://127.0.0.1:54399/say', { body: JSON.stringify(answer) });
if (!said.ok) throw new Error('Start the made-up Gemini first: node e2e/fake-gemini.mjs');
