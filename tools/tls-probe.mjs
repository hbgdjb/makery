import tls from 'node:tls';
import crypto from 'node:crypto';

const host = process.argv[2] || '10.0.2.2';
const port = Number(process.argv[3] || 9450);
const socket = tls.connect({ host, port, rejectUnauthorized: false, servername: 'localhost' }, () => {
  const cert = socket.getPeerCertificate();
  const fingerprint = crypto.createHash('sha256').update(cert.raw).digest('hex').toUpperCase().match(/.{2}/g).join(':');
  console.log('TLS_OK', host + ':' + port, 'SHA256:' + fingerprint);
  socket.end();
});
socket.setTimeout(6000, () => {
  console.log('TLS_TIMEOUT');
  socket.destroy();
  process.exit(1);
});
socket.on('error', (error) => {
  console.log('TLS_ERROR', error.code || '', error.message);
  process.exit(1);
});
