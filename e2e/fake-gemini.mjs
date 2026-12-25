// A stand-in for Gemini while Maestro runs, for the LOCAL stack only: node e2e/fake-gemini.mjs
// It answers nothing until a flow asks (scripts/say_gemini.js), and then only the next photo, so
// other photos in the local database stay unchecked.
import { createServer } from 'node:http';

const clear = { face: false, screen: false, name: false, xray: false, patient_document: false, can_assess: true };
let next = null;
createServer((request, response) => {
  let text = '';
  request.on('data', (chunk) => (text += chunk));
  request.on('end', () => {
    if (request.url === '/say') {
      next = { ...clear, ...JSON.parse(text) };
      response.writeHead(200).end();
      return;
    }
    if (!next) {
      response.writeHead(503).end();
      return;
    }
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(next) }] } }] }));
    next = null;
  });
}).listen(54399);
