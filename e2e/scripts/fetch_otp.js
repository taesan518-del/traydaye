// Reads the latest one-time code sent to EMAIL from the local Mailpit inbox. Outputs: output.otp
const mailpit = 'http://127.0.0.1:54324';
let otp = null;
for (let attempt = 0; attempt < 20 && otp === null; attempt++) {
  const search = json(http.get(mailpit + '/api/v1/search?query=' + encodeURIComponent('to:"' + EMAIL + '"')).body);
  if (search.messages && search.messages.length > 0) {
    const message = json(http.get(mailpit + '/api/v1/message/' + search.messages[0].ID).body);
    const match = /\b(\d{6})\b/.exec(message.Text);
    if (match) otp = match[1];
  }
  if (otp === null) {
    const until = Date.now() + 500;
    while (Date.now() < until) {
      // Wait for delivery.
    }
  }
}
if (otp === null) throw new Error('No one-time code arrived for ' + EMAIL);
output.otp = otp;
