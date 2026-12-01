const url = process.argv[2] || 'wss://10.0.2.2:9450/mobile';
const ws = new WebSocket(url);
const timer = setTimeout(() => {
  console.log('WS_TIMEOUT');
  process.exit(1);
}, 8000);
ws.onopen = () => {
  console.log('WS_OPEN');
  ws.send(JSON.stringify({ v: 1, id: 'h1', method: 'sys.hello', params: {} }));
};
ws.onmessage = (event) => {
  console.log('WS_MESSAGE', String(event.data).slice(0, 160));
  clearTimeout(timer);
  ws.close();
  process.exit(0);
};
ws.onerror = (event) => {
  console.log('WS_ERROR', event.message || String(event));
  process.exit(1);
};
