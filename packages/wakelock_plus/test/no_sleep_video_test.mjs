import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../lib/assets/no_sleep.js', import.meta.url), 'utf8');

test('overlapping fallback enables share playback, propagate errors and retry', async () => {
  let attempts = 0;
  let resolve;
  let reject;
  const video = {
    paused: true,
    play() {
      attempts++;
      return new Promise((ok, fail) => {
        resolve = () => { this.paused = false; ok(); };
        reject = fail;
      });
    },
    pause() { this.paused = true; },
    setAttribute() {},
    appendChild() {},
    addEventListener() {},
  };
  const context = vm.createContext({
    navigator: {},
    document: { createElement: tag => tag === 'video' ? video : {} },
  });
  vm.runInContext(source, context);
  const api = context.Wakelock;
  const failure = Promise.allSettled([api.toggle(true), api.toggle(true)]);
  assert.equal(attempts, 1);
  reject(new Error('denied'));
  for (const result of await failure) {
    assert.equal(result.status, 'rejected');
    assert.match(result.reason, /denied/);
  }
  const retry = Promise.all([api.toggle(true), api.toggle(true)]);
  assert.equal(attempts, 2);
  resolve();
  await retry;
  assert.equal(await api.enabled(), true);
  await api.toggle(false);
  assert.equal(await api.enabled(), false);
});
