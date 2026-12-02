#!/usr/bin/env node
/**
 * OHAZUKU client tester.
 *
 * Proves the authorization model end-to-end from a second app's point of view.
 * Run it after mapping the watch's gateway to this PC:
 *
 *   hdc -t <target> fport tcp:19750 tcp:19750
 *
 * Usage:
 *   node oz-client.mjs caps
 *   node oz-client.mjs whoami  --token <TOKEN> --bundle com.example.app
 *   node oz-client.mjs device.model --token <TOKEN> --bundle com.example.app
 *   node oz-client.mjs whoami  --token <TOKEN> --bundle com.other.app   # expect 403
 */
const HOST = process.env.OZ_HOST || '127.0.0.1';
const PORT = Number(process.env.OZ_PORT || 19750);

function arg(name, fallback) {
  const i = process.argv.indexOf('--' + name);
  return i >= 0 && process.argv[i + 1] ? process.argv[i + 1] : fallback;
}

async function call(method, path, headers, body) {
  const res = await fetch(`http://${HOST}:${PORT}${path}`, {
    method,
    headers: Object.assign({ 'Content-Type': 'application/json' }, headers),
    body: body ? JSON.stringify(body) : undefined
  });
  const text = await res.text();
  let json;
  try { json = JSON.parse(text); } catch { json = { raw: text }; }
  return { status: res.status, json };
}

const cmd = process.argv[2];
if (!cmd) {
  console.log('usage: node oz-client.mjs <cap|"caps"> [--token T] [--bundle B]');
  process.exit(2);
}

if (cmd === 'caps') {
  const r = await call('GET', '/v1/caps', {}, null);
  console.log('status', r.status);
  for (const c of (r.json.caps || [])) {
    console.log(`  ${c.name.padEnd(18)} tier=${c.tier}  ${c.title}`);
  }
  process.exit(0);
}

const token = arg('token', '');
const bundle = arg('bundle', '');
if (!token || !bundle) {
  console.log('need --token and --bundle (token is minted inside OHAZUKU, see 授权页)');
  process.exit(2);
}

const r = await call('POST', '/v1/invoke',
  { 'X-Oz-Token': token, 'X-Oz-Bundle': bundle },
  { cap: cmd, bundle });

console.log('status', r.status);
console.log(JSON.stringify(r.json, null, 1));
process.exit(r.json.ok ? 0 : 1);
