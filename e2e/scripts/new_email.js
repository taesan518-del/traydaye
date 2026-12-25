// A fresh address and username for each run. Local Auth delivers the email to Mailpit.
// Outputs: output.email, output.username
const now = Date.now();
output.email = 'maestro' + now + '@example.test';
output.username = 'mina_' + now;
