// node tests/hermes.test.js src/services/hermes.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const src = fs.readFileSync(process.argv[2], 'utf8').replace(/^\.pragma library.*$/m, '');
const H = new Function(`${src}; return { subscribe, parse, command, detail, key, hold, reason };`)();
const base = { v: 1, owner: 'w2:7', seq: 42, state: 'listening', mode: 'ptt', mic: true,
    muted: false, voice: true, thread: true, transcript: 'hello', reply: '', tool: '', error: '' };
const parse = (change, prev) => H.parse(JSON.stringify({...base, ...change}), prev);
assert.deepEqual(JSON.parse(H.subscribe()), { v: 1, cmd: 'subscribe', fullReply: true });
assert.equal(parse({reply:'a'.repeat(20000),result:true}).reply.length, 20000);
assert.equal(parse({wakeArmed:'yes'}), null);
const ready = parse({mode:'ptt',wakeArmed:true,controls:true});
const press = {};
H.key(press,ready,true,1);
assert.equal(JSON.parse(H.hold(press,ready)).cmd,'ptt');
const talking = parse({mode:'conversation',busy:true,working:true,controls:true,task:'abc'});
assert.equal(JSON.parse(H.key({},talking,true,2)).cmd,'hangup');
assert.equal(JSON.parse(H.command(talking,'hangup')).cmd,'hangup');
assert.equal(JSON.parse(H.command(talking,'stopTask')).cmd,'stopTask');
assert.equal(H.command(ready,'stopTask'),'');
const s = parse({});
assert.equal(H.detail(s), 'hello');
assert.equal(H.detail(parse({transcript: 'hello again', seq: 43}, s)), 'hello again');
assert.equal(H.detail(parse({state: 'working', tool: 'search'})), 'search');
assert.equal(H.detail(parse({state: 'idle', reply: 'Done.\nDetails', voice: false})), 'Done.\nDetails');
assert.equal(parse({agent: 42}), null);
assert.equal(parse({engine: {}}), null);
assert.equal(parse({active: 'yes'}), null);
assert.equal(H.detail(parse({state: 'speaking', reply: 'answer'})), 'answer');
assert.equal(H.detail(parse({state: 'error', error: 'Disconnected'})), 'Disconnected');
assert.equal(H.detail(parse({state: 'idle'})), '');
for (const bad of [{v:2}, {seq:41}, {seq:42}, {owner:''}, {state:'bad'}, {mic:1}, {mode:'always'}, {reply:3}])
    assert.equal(parse(bad, s), null);
assert.equal(H.parse('{'), null);
assert.equal(H.parse('x'.repeat(8193)), null);
assert.equal(H.command(null, 'cancel'), '');
assert.equal(H.command(s, 'prompt.submit'), '');
assert.equal(H.command(s, 'mode', 'bad'), '');
assert.equal(H.command(s, 'mute', 'false'), '');
assert.equal(H.command(parse({thread:false}), 'open'), '');
for (const [cmd, value] of [['mute', true], ['voice', false], ['mode', 'conversation'], ['open'], ['cancel']]) {
    const line = H.command(s, cmd, value);
    assert.ok(line.endsWith('\n'));
    assert.deepEqual(JSON.parse(line), {v:1, owner:s.owner, cmd, ...(value === undefined ? {} : {value})});
}
const g = {};
const edge = (down, now, state=s) => H.key(g, state, down, now);
assert.equal(edge(true, 100), '');
assert.equal(edge(true, 110), '');
assert.equal(JSON.parse(H.hold(g, s)).value, true);
assert.equal(H.hold(g, s), '');
assert.deepEqual(JSON.parse(edge(false, 500)), {v:1, owner:s.owner, cmd:'ptt', value:false});
assert.equal(edge(true, 600), '');
assert.equal(edge(false, 660), '');
assert.equal(JSON.parse(edge(true, 800)).value, 'conversation');
assert.equal(H.hold(g, s), '');
const talk = parse({mode:'conversation'});
assert.equal(edge(false, 1200, talk), '');
assert.equal(JSON.parse(edge(true, 1300, talk)).value, 'ptt');
assert.equal(edge(false, 1400), '');
edge(true, 2000);
assert.equal(H.hold(g, parse({owner:'other'})), '');
assert.equal(edge(false, 2400), '');
for (const [state, why] of [[null,'Desktop offline'], [parse({muted:true}),'Microphone muted'], [parse({mode:'off'}),'Voice is off'], [parse({busy:true}),'Composer busy']]) {
    assert.equal(H.reason(state), why);
    assert.equal(edge(true, 3000, state), '');
    assert.equal(H.hold(g, state), '');
    assert.equal(edge(false, 3500, state), '');
}
console.log('Hermes mirror protocol and gestures OK');