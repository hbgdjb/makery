import test from 'node:test';
import assert from 'node:assert/strict';
import { withSessionId } from '../lib/index.js';

test('session events carry their sessionId so clients can filter broadcasts', () => {
  const message = { id: 'm1', role: 'assistant', text: 'hi', ts: 1 };
  const tagged = withSessionId(message, 's1');
  assert.deepEqual(tagged, { ...message, sessionId: 's1' });
  assert.equal(withSessionId(tagged, 's1'), tagged, 'already tagged payload is left untouched');

  const snapshot = { sessionId: 's2', cursor: 1 };
  assert.equal(withSessionId(snapshot, 's1'), snapshot, 'an explicit sessionId wins');

  assert.equal(withSessionId(message, undefined), message);
  assert.equal(withSessionId(null, 's1'), null);
  assert.equal(withSessionId('text', 's1'), 'text');
  assert.deepEqual(withSessionId([1, 2], 's1'), [1, 2]);
});
