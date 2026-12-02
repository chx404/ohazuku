/**
 * HdcWire -- minimal HarmonyOS hdc client, written for the OHAZUKU probe.
 *
 * It speaks just enough of the hdcd protocol to authenticate against the
 * device-local daemon and run one shell command at a time.
 *
 * Protocol facts (all derived from a working reference implementation and,
 * where marked, verified on NIZ-AL00):
 *
 *   frame   11-byte header: 'H''W' 00 00 01 00 | protoLen (LE uint16) | 00 |
 *           payloadLen (BE uint16); then proto, then payload
 *   proto   protobuf: 1=channel, 2=command, 3=0, 4=9
 *   state   protobuf payload: 1="OHOS HDC", 2=state, 3=timestamp(sec),
 *           4=target, 5=auth, 6=version
 *   hello   cmd=1 state=0, auth=HELLO_AUTH, target="127.0.0.1:<port>"
 *   auth    cmd=1 state=3, auth="<hostTag>\x0c<pem>"
 *   nonce   device replies state=2 with the challenge in text field 5
 *   proof   cmd=1 state=2, auth=base64(RSA3072-PSS-SHA512(nonce ASCII))
 *   ok      device text contains "SUCCESS"
 *   exec    cmd=1001, payload = the raw command string, channel increments
 *
 * The device-local authorization key is managed by HUKS.
 */
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { getHdcPublicKey, signHdcChallenge } from './OzKey';

const VER_TAG: string = 'Ver: 3.2.0f73c487f8b34a2ba5';
const HELLO_AUTH: string =
  'authtype        1               1supportfeatures 29              Ver: 3.2.0f,TCP,win,heartbeat';
const HOST_TAG: string = 'OHAZUKU-WATCH';
const SEP: string = '\x0c';

const CMD_HELLO: number = 1;
const CMD_SHELL: number = 1001;
const PROTO_FLAG: number = 9;

/** Everything goes to hilog so the desktop can read it over hdc without a screen. */
function ozlog(msg: string): void {
  console.info('[OZPROBE] ' + msg);
}

/**
 * The hdc handshake payload is a space-padded text TLV carried inside protobuf
 * field 5, not a bare string:
 *   tag    : 16 bytes, space padded
 *   length : 16 bytes, decimal byte count, space padded
 *   value  : length bytes
 * Sending the PEM bare is why the daemon answered "[E000010]:Auth failed":
 * it never found a "pubkey" tag, so it verified against nothing.
 */
function tlvAppend(tlv: string, tag: string, val: string): string {
  let t: string = tag;
  while (t.length < 16) { t += ' '; }
  let l: string = val.length.toString();
  while (l.length < 16) { l += ' '; }
  return tlv + t + l + val;
}

/** hdcd state machine values seen in the state message. */
const ST_HELLO: number = 0;
const ST_AUTH_SEND_KEY: number = 3;
const ST_AUTH_CHALLENGE: number = 2;
const ST_AUTH_OK: number = 4;

export class ExecResult {
  code: number = 0;
  stdout: string = '';
  stderr: string = '';
  costMs: number = 0;
}

class Frame {
  channel: number = 0;
  command: number = 0;
  payload: Uint8Array = new Uint8Array(0);
}

class StateMsg {
  state: number = 0;
  text: string = '';
  raw: string = '';
}

// ---------------------------------------------------------------- byte helpers

/**
 * Hand-rolled UTF-8 encoder.
 *
 * util.TextEncoder.encodeInto('') returns undefined on this device, which is
 * how an empty protobuf field (target='' in the auth state) killed the whole
 * handshake with "cannot read property length of undefined". A deterministic
 * encoder removes that dependency entirely.
 */
function utf8Encode(s: string): Uint8Array {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    const c: number = s.charCodeAt(i);
    if (c < 0x80) {
      out.push(c);
    } else if (c < 0x800) {
      out.push(0xC0 | (c >> 6));
      out.push(0x80 | (c & 0x3F));
    } else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const c2: number = s.charCodeAt(i + 1);
      if (c2 >= 0xDC00 && c2 <= 0xDFFF) {
        const cp: number = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00);
        out.push(0xF0 | (cp >> 18));
        out.push(0x80 | ((cp >> 12) & 0x3F));
        out.push(0x80 | ((cp >> 6) & 0x3F));
        out.push(0x80 | (cp & 0x3F));
        i++;
      } else {
        out.push(0xE0 | (c >> 12));
        out.push(0x80 | ((c >> 6) & 0x3F));
        out.push(0x80 | (c & 0x3F));
      }
    } else {
      out.push(0xE0 | (c >> 12));
      out.push(0x80 | ((c >> 6) & 0x3F));
      out.push(0x80 | (c & 0x3F));
    }
  }
  return new Uint8Array(out);
}

function utf8Decode(b: Uint8Array): string {
  try {
    const dec = new util.TextDecoder('utf-8');
    return dec.decodeToString(b);
  } catch (err) {
    return '';
  }
}

function concat(list: Uint8Array[]): Uint8Array {
  let total: number = 0;
  for (let i = 0; i < list.length; i++) {
    total += list[i].length;
  }
  const out = new Uint8Array(total);
  let off: number = 0;
  for (let i = 0; i < list.length; i++) {
    out.set(list[i], off);
    off += list[i].length;
  }
  return out;
}

function varint(v: number): Uint8Array {
  const tmp: number[] = [];
  let n: number = v;
  while (n > 0x7F) {
    tmp.push((n & 0x7F) | 0x80);
    n = n >>> 7;
  }
  tmp.push(n & 0x7F);
  return new Uint8Array(tmp);
}

// ---------------------------------------------------------------- protobuf bits

function pbInt(field: number, value: number): Uint8Array {
  return concat([varint((field << 3) | 0), varint(value)]);
}

function pbStr(field: number, text: string): Uint8Array {
  const body: Uint8Array = utf8Encode(text);
  return concat([varint((field << 3) | 2), varint(body.length), body]);
}

class PbField {
  field: number = 0;
  isBinary: boolean = false;
  num: number = 0;
  str: string = '';
  bin: Uint8Array = new Uint8Array(0);
}

/** Returns null when the buffer is not a clean protobuf message. */
function pbParse(buf: Uint8Array): PbField[] | null {
  const out: PbField[] = [];
  let i: number = 0;
  while (i < buf.length) {
    let tag: number = 0;
    let shift: number = 0;
    let ok: boolean = false;
    while (i < buf.length) {
      const b: number = buf[i];
      i++;
      tag |= (b & 0x7F) << shift;
      shift += 7;
      if ((b & 0x80) === 0) { ok = true; break; }
      if (shift > 28) { return null; }
    }
    if (!ok || tag === 0) { return null; }
    const field: number = tag >>> 3;
    const wire: number = tag & 7;
    const item: PbField = new PbField();
    item.field = field;
    if (wire === 0) {
      let v: number = 0;
      let s2: number = 0;
      let done: boolean = false;
      while (i < buf.length) {
        const b: number = buf[i];
        i++;
        v += (b & 0x7F) * Math.pow(2, s2);
        s2 += 7;
        if ((b & 0x80) === 0) { done = true; break; }
        if (s2 > 35) { return null; }
      }
      if (!done) { return null; }
      item.num = v;
      out.push(item);
    } else if (wire === 2) {
      let len: number = 0;
      let s3: number = 0;
      let done2: boolean = false;
      while (i < buf.length) {
        const b: number = buf[i];
        i++;
        len += (b & 0x7F) * Math.pow(2, s3);
        s3 += 7;
        if ((b & 0x80) === 0) { done2 = true; break; }
        if (s3 > 28) { return null; }
      }
      if (!done2 || len < 0 || i + len > buf.length) { return null; }
      const slice = buf.slice(i, i + len);
      i += len;
      item.bin = slice;
      const text: string = utf8Decode(slice);
      // A length-delimited field is treated as text only when it round-trips.
      if (text.length > 0 || len === 0) {
        item.str = text;
      } else {
        item.isBinary = true;
      }
      out.push(item);
    } else if (wire === 5) {
      i += 4;
    } else if (wire === 1) {
      i += 8;
    } else {
      return null;
    }
    if (i > buf.length) { return null; }
  }
  return out;
}

function fieldNum(fields: PbField[], f: number): number {
  for (let i = 0; i < fields.length; i++) {
    if (fields[i].field === f && !fields[i].isBinary) { return fields[i].num; }
  }
  return 0;
}

function fieldText(fields: PbField[], f: number): string {
  for (let i = 0; i < fields.length; i++) {
    if (fields[i].field === f && !fields[i].isBinary) { return fields[i].str; }
  }
  return '';
}

// ---------------------------------------------------------------- framing

function buildFrame(command: number, payload: Uint8Array, channel: number): Uint8Array {
  const proto: Uint8Array = concat([
    pbInt(1, channel),
    pbInt(2, command),
    pbInt(3, 0),
    pbInt(4, PROTO_FLAG)
  ]);
  const head = new Uint8Array(11);
  head[0] = 0x48;                              // 'H'
  head[1] = 0x57;                              // 'W'
  head[2] = 0; head[3] = 0;                     // reserved
  head[4] = 1; head[5] = 0;                     // version
  head[6] = proto.length & 0xFF;                 // proto length, little endian
  head[7] = (proto.length >> 8) & 0xFF;
  head[8] = 0;
  head[9] = (payload.length >> 8) & 0xFF;        // payload length, big endian
  head[10] = payload.length & 0xFF;
  return concat([head, proto, payload]);
}

function statePayload(state: number, auth: string, target: string, ver: string): Uint8Array {
  const parts: Uint8Array[] = [];
  parts.push(pbStr(1, 'OHOS HDC'));
  parts.push(pbInt(2, state));
  parts.push(pbInt(3, state === ST_HELLO ? Math.floor(Date.now() / 1000) : 0));
  parts.push(pbStr(4, target));
  parts.push(pbStr(5, auth));
  parts.push(pbStr(6, ver));
  return concat(parts);
}

/** Strip control noise that hdcd sprinkles into text fields. */
function cleanText(s: string): string {
  let out: string = '';
  for (let i = 0; i < s.length; i++) {
    const c: number = s.charCodeAt(i);
    if (c === 0) { continue; }
    if (c < 9) { continue; }
    if (c > 13 && c < 32) { continue; }
    out += s.charAt(i);
  }
  return out;
}

// ---------------------------------------------------------------- the client

export class HdcWire {
  private tcp: socket.TCPSocket | null = null;
  private rx: Uint8Array = new Uint8Array(0);
  private ready: boolean = false;
  private channel: number = 0;
  private scratch: string = '';

  /** Last human-readable reason a step failed. */
  lastError: string = '';
  /** True once the daemon said it is waiting for on-device approval. */
  promptPending: boolean = false;
  /** Coarse progress label, useful on a tiny screen. */
  phase: string = '';

  isReady(): boolean {
    return this.ready && this.tcp !== null;
  }

  /** Raw text captured from frames that arrive while no command is running. */
  peekScratch(): string {
    return this.scratch;
  }

  private onMessage(chunk: Uint8Array): void {
    this.rx = concat([this.rx, chunk]);
  }

  async connect(host: string, port: number): Promise<boolean> {
    this.close();
    this.lastError = '';
    this.phase = 'tcp';
    this.promptPending = false;
    this.rx = new Uint8Array(0);
    this.scratch = '';
    ozlog('connect start');

    const sock: socket.TCPSocket = socket.constructTCPSocketInstance();
    const opts: socket.TCPConnectOptions = {
      address: { address: host, port: port, family: 1 },
      timeout: 4000
    };
    try {
      await sock.connect(opts);
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'connect ' + e.code.toString() + ' ' + e.message;
      try { await sock.close(); } catch (err2) { }
      return false;
    }

    // Listeners are attached only after connect resolves: the reference
    // implementation does the same, and hdcd speaks only after our hello.
    sock.on('message', (info: socket.SocketMessageInfo) => {
      this.onMessage(new Uint8Array(info.message));
    });
    sock.on('close', () => {
      this.ready = false;
    });
    sock.on('error', (err: BusinessError) => {
      this.ready = false;
      this.lastError = 'socket error ' + err.code.toString() + ' ' + err.message;
    });
    this.tcp = sock;

    if (!await this.handshake(host, port)) {
      this.close();
      return false;
    }
    this.ready = true;
    this.channel = 0;
    this.rx = new Uint8Array(0);   // drop handshake remnants
    return true;
  }

  private async handshake(host: string, port: number): Promise<boolean> {
    // ---- greet ------------------------------------------------------------
    // The daemon speaks first with its banner. Waiting for it avoids the
    // "hello: no reply" flakes seen when we spoke first on a reused socket.
    this.phase = 'hello';
    const target: string = host + ':' + port.toString();
    let banner: string = '';
    const greet: Frame | null = await this.readFrame(1200);
    if (greet !== null) {
      banner += utf8Decode(greet.payload);
    }
    if (banner.length === 0) {
      if (!await this.sendFrame(buildFrame(CMD_HELLO, statePayload(ST_HELLO, HELLO_AUTH, target, this.verStr), 0))) {
        return false;
      }
      const helloEnd: number = Date.now() + 1500;
      while (Date.now() < helloEnd) {
        const frame: Frame | null = await this.readFrame(1500);
        if (frame === null) { continue; }
        banner += utf8Decode(frame.payload);
      }
    }
    if (banner.length === 0) {
      this.lastError = 'hello: no reply';
      return false;
    }
    this.scratch = cleanText(banner).substring(0, 200);
    ozlog('hello banner=' + this.scratch.split('\n').join(' '));

    this.phase = 'key';
    let pem: string;
    try {
      pem = this.toPem(await getHdcPublicKey());
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'key store: ' + e.message;
      ozlog('key store failed, code=' + String(e.code));
      return false;
    }

    this.phase = 'auth-send';
    // daemon.cpp:445 GetHostPubkeyInfo splits on \x0C:
    //   hostname = buf[0 .. sep) , pubkey = buf[sep+1 ..]
    // Anything else (including TLV) fails the parse and the daemon skips the
    // authorization dialog entirely, answering E000003 forever.
    const authText: string = HOST_TAG + SEP + pem;
    try {
      const payload: Uint8Array = statePayload(ST_AUTH_SEND_KEY, authText, '', this.verStr);
      ozlog('state3 payload=' + payload.length.toString());
      const frameBytes: Uint8Array = buildFrame(CMD_HELLO, payload, 0);
      ozlog('state3 frame=' + frameBytes.length.toString());
      if (!await this.sendFrame(frameBytes)) {
        ozlog('state3 send failed: ' + this.lastError);
        return false;
      }
      ozlog('state3 sent');
    } catch (err) {
      const e = err as Error;
      const stack: string = e.stack === undefined ? '(no stack)' : e.stack;
      ozlog('state3 THROW ' + e.name + ': ' + e.message + ' || ' + stack);
      this.lastError = 'state3 ' + e.message;
      return false;
    }

    // ---- wait for the challenge -------------------------------------------
    this.phase = 'nonce';
    let nonce: string = '';
    // Short budget while the device is silent, but once it says "you are not
    // authorized yet" it is waiting for a human to tap Allow on the watch, so
    // the budget stretches and the sweep stops chasing other encodings.
    let nonceEnd: number = Date.now() + 6000;
    while (Date.now() < nonceEnd) {
      const frame: Frame | null = await this.readFrame(1200);
      if (frame === null) { continue; }
      const st: StateMsg = this.parseState(frame.payload);
      ozlog('auth-frame state=' + st.state.toString());
      if (st.state === ST_AUTH_CHALLENGE && st.text.length > 0) {
        nonce = st.text;
        break;
      }
      const low: string = st.text;
      if (low.indexOf('E000002') >= 0) {
        // Public key parsed and not yet trusted: the daemon has just launched
        // the system dialog. Wait long enough for a human to tap Allow.
        if (!this.promptPending) {
          this.promptPending = true;
          ozlog('E000002: dialog launched, waiting 90s for the tap');
        }
        this.phase = 'prompt';
        this.lastError = 'tap Allow on the watch';
        nonceEnd = Date.now() + 90000;
        continue;
      }
      if (low.indexOf('E000003') >= 0) {
        // Either the user denied, or GetHostPubkeyInfo failed (bad payload).
        this.phase = 'refused';
        this.lastError = 'E000003 refused: ' + st.text;
        ozlog('E000003: ' + st.text.substring(0, 120));
        return false;
      }
      if (st.state === ST_AUTH_OK) {
        this.lastError = st.text.length > 0 ? st.text : 'device refused';
        return false;
      }
    }
    if (nonce.length === 0) {
      this.lastError = this.lastError.length > 0
        ? this.lastError
        : 'nonce: device sent no challenge';
      return false;
    }

    // ---- sign and prove ----------------------------------------------------
    this.phase = 'sign';
    let sig: Uint8Array;
    try {
      sig = await signHdcChallenge(utf8Encode(nonce));
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'sign: ' + e.message;
      ozlog('sign failed, code=' + String(e.code));
      return false;
    }
    const b64: util.Base64Helper = new util.Base64Helper();
    // The daemon issues the challenge under tag "token"; the proof goes back
    // under that same tag, the only one it defines for it.
    // AuthVerify() receives handshake.buf and base64-decodes it directly as the
    // signature, so the payload must be the bare base64 string.
    const proof: string = b64.encodeToStringSync(sig);
    // Capture the exact bytes we send so the desktop can verify them with
    // OpenSSL; if that fails while HCF's own verify passes, the framework's
    // PSS output is non-standard and must be hand-rolled.
    ozlog('SIG64 token=' + nonce + ' sig=' + proof);
    this.phase = 'auth-verify';
    if (!await this.sendFrame(buildFrame(CMD_HELLO, statePayload(ST_AUTH_CHALLENGE, proof, '', this.verStr), 0))) {
      return false;
    }

    // ---- wait for SUCCESS --------------------------------------------------
    const okEnd: number = Date.now() + 4000;
    while (Date.now() < okEnd) {
      const frame: Frame | null = await this.readFrame(1200);
      if (frame === null) { continue; }
      const st: StateMsg = this.parseState(frame.payload);
      const all: string = st.raw + st.text;
      ozlog('verdict state=' + st.state.toString() + ' text=' + st.text.substring(0, 120));
      if (all.indexOf('E0000') >= 0) {
        // Any E0000xx is a verdict; none of them mean success.
        this.lastError = st.text.length > 0 ? st.text : all;
        return false;
      }
      // No error code in this frame: the daemon accepted the proof and the
      // session continues. Trust it and let exec() prove it.
      this.phase = 'ready';
      return true;
    }
    this.lastError = 'auth: no verdict from device';
    return false;
  }

  private toPem(der: Uint8Array): string {
    const b64: util.Base64Helper = new util.Base64Helper();
    const encoded: string = b64.encodeToStringSync(der);
    let body: string = '';
    for (let i = 0; i < encoded.length; i += 64) {
      const end: number = Math.min(i + 64, encoded.length);
      body += encoded.substring(i, end) + '\n';
    }
    return '-----BEGIN PUBLIC KEY-----\n' + body + '-----END PUBLIC KEY-----\n';
  }

  /** Handshake version string. daemon.cpp:869 rejects anything < "Ver: 3.0.0b". */
  private verStr: string = 'Ver: 3.2.0f73c487f8b34a2ba5';

  setVersion(v: string): void {
    this.verStr = v;
  }

  private parseState(payload: Uint8Array): StateMsg {
    const msg: StateMsg = new StateMsg();
    msg.raw = cleanText(utf8Decode(payload));
    const fields: PbField[] | null = pbParse(payload);
    if (fields === null) {
      msg.text = '';
      return msg;
    }
    msg.state = fieldNum(fields, 2);
    // The reference reads both the challenge and the verdict from field 5 only.
    // Joining every text field would splice target and version into the nonce
    // and produce a signature the device can never accept.
    msg.text = cleanText(fieldText(fields, 5));
    return msg;
  }

  private async sendFrame(bytes: Uint8Array): Promise<boolean> {
    const sock = this.tcp;
    if (sock === null) {
      this.lastError = 'send: no socket';
      return false;
    }
    const opts: socket.TCPSendOptions = { data: bytes.buffer as ArrayBuffer };
    try {
      await sock.send(opts);
      return true;
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'send ' + e.code.toString() + ' ' + e.message;
      return false;
    }
  }

  /** Pull one complete frame out of the receive buffer, waiting up to timeoutMs. */
  private async readFrame(timeoutMs: number): Promise<Frame | null> {
    const deadline: number = Date.now() + timeoutMs;
    while (true) {
      const parsed: Frame | null = this.tryParseFrame();
      if (parsed !== null) { return parsed; }
      if (Date.now() >= deadline) { return null; }
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => { resolve(); }, 20);
      });
    }
  }

  private tryParseFrame(): Frame | null {
    const buf: Uint8Array = this.rx;
    if (buf.length < 11) { return null; }
    if (buf[0] !== 0x48 || buf[1] !== 0x57) {
      this.rx = new Uint8Array(0);
      return null;
    }
    const protoLen: number = buf[6] | (buf[7] << 8);
    const payloadLen: number = (buf[9] << 8) | buf[10];
    // Sanity caps: a desynchronised stream must not make us wait for gigabytes.
    if (protoLen > 65535 || payloadLen > 1048576) {
      this.rx = new Uint8Array(0);
      this.lastError = 'frame desync (proto=' + protoLen.toString() + ')';
      return null;
    }
    const total: number = 11 + protoLen + payloadLen;
    if (buf.length < total) { return null; }

    const protoBytes: Uint8Array = buf.slice(11, 11 + protoLen);
    const frame: Frame = new Frame();
    frame.payload = buf.slice(11 + protoLen, total);
    const protoFields: PbField[] | null = pbParse(protoBytes);
    if (protoFields !== null) {
      frame.channel = fieldNum(protoFields, 1);
      frame.command = fieldNum(protoFields, 2);
    }
    this.rx = buf.slice(total);
    return frame;
  }

  /** Run one shell command; hdcd has no PTY and no exit code, so we fabricate both. */
  async exec(cmd: string, timeoutMs: number): Promise<ExecResult> {
    const result: ExecResult = new ExecResult();
    const started: number = Date.now();
    if (!this.isReady()) {
      result.code = 503;
      result.stderr = 'not connected';
      return result;
    }
    this.channel++;
    const chn: number = this.channel;
    // hdcd reports no exit status, so the command carries its own sentinel.
    const mark: string = '__OZ' + chn.toString() + 'E__';
    const wrapped: string = cmd + '; echo ' + mark + '$?__';
    if (!await this.sendFrame(buildFrame(CMD_SHELL, utf8Encode(wrapped), chn))) {
      result.code = 503;
      result.stderr = this.lastError;
      return result;
    }

    let out: string = '';
    let frames: number = 0;
    let idleSince: number = Date.now();
    const deadline: number = started + timeoutMs;
    while (Date.now() < deadline) {
      const frame: Frame | null = await this.readFrame(150);
      if (frame !== null) {
        out += this.payloadText(frame.payload);
        frames++;
        idleSince = Date.now();
        if (out.indexOf(mark) >= 0) { break; }
        continue;
      }
      // Quiet link: the idle budget is per-frame-count, not per-byte.
      const idleLimit: number = frames > 64 ? 2500 : 700;
      if (Date.now() - idleSince > idleLimit) { break; }
    }

    let code: number = 0;
    const at: number = out.indexOf(mark);
    if (at >= 0) {
      const rest: string = out.substring(at + mark.length);
      const closeAt: number = rest.indexOf('__');
      const codeText: string = closeAt >= 0 ? rest.substring(0, closeAt) : rest;
      const parsed: number = Number.parseInt(codeText.trim(), 10);
      code = Number.isNaN(parsed) ? 0 : parsed;
      out = out.substring(0, at);
    } else {
      code = out.length > 0 ? 0 : 504;
    }

    result.stdout = out;
    result.code = code;
    result.costMs = Date.now() - started;
    if (out.length === 0 && code === 504) {
      result.stderr = 'no output within timeout';
    }
    return result;
  }

  /**
   * Shell replies are raw UTF-8 payloads, never protobuf. The reference parses
   * fields first and falls back to raw text, which can rewrite output that
   * happens to look like a protobuf message; for cmd=1001 raw is the truth.
   */
  private payloadText(payload: Uint8Array): string {
    return cleanText(utf8Decode(payload));
  }

  close(): void {
    this.ready = false;
    const sock = this.tcp;
    this.tcp = null;
    this.rx = new Uint8Array(0);
    if (sock !== null) {
      try { sock.close(); } catch (err) { }
    }
  }
}
