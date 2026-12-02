/**
 * OzServer -- the local gateway that authorized apps talk to.
 *
 * Listens on 127.0.0.1 only. A client must present a token that the device
 * owner minted inside the app, and the token is bound to that client's bundle
 * name; a stolen token is useless from another app.
 *
 * Protocol (deliberately tiny):
 *   GET  /v1/caps                        -> list of capabilities
 *   POST /v1/invoke                      -> { cap, args: {bundle?: string} }
 *        headers: X-Oz-Token, X-Oz-Bundle
 *   Responses: { code, ok, data?, reason? }
 */
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { OzGrant, CAPS, Capability, Verdict, AuditEntry } from './OzGrant';
import { HdcWire, ExecResult } from './HdcWire';

class InvokeBody {
  cap: string = '';
  bundle: string = '';
}

/** UTF-8 byte length: Content-Length must be bytes, not UTF-16 code units. */
function utf8Len(s: string): number {
  let n: number = 0;
  for (let i = 0; i < s.length; i++) {
    const c: number = s.charCodeAt(i);
    if (c < 0x80) {
      n += 1;
    } else if (c < 0x800) {
      n += 2;
    } else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      n += 4;
      i++;
    } else {
      n += 3;
    }
  }
  return n;
}

function jsonEscape(s: string): string {
  let out: string = '';
  for (let i = 0; i < s.length; i++) {
    const c: string = s.charAt(i);
    if (c === '"') { out += '\\"'; }
    else if (c === '\\') { out += '\\\\'; }
    else if (c === '\n') { out += '\\n'; }
    else if (c === '\r') { out += '\\r'; }
    else if (c === '\t') { out += '\\t'; }
    else if (s.charCodeAt(i) < 32) { out += ' '; }
    else { out += c; }
  }
  return out;
}

function headerValue(head: string, name: string): string {
  const lines: string[] = head.split('\n');
  const key: string = name.toLowerCase() + ':';
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].replace('\r', '').trim();
    if (line.toLowerCase().indexOf(key) === 0) {
      return line.substring(key.length).trim();
    }
  }
  return '';
}

export class OzServer {
  private grant: OzGrant;
  private wire: HdcWire;
  private srv: socket.TCPSocketServer | null = null;
  private port: number = 19750;
  listening: boolean = false;
  lastError: string = '';
  calls: number = 0;

  constructor(grant: OzGrant, wire: HdcWire, port: number) {
    this.grant = grant;
    this.wire = wire;
    this.port = port;
  }

  async start(): Promise<boolean> {
    if (this.srv !== null) { return true; }
    const s: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    try {
      const addr: socket.NetAddress = { address: '127.0.0.1', port: this.port, family: 1 };
      await s.listen(addr);
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'listen ' + e.code.toString() + ' ' + e.message;
      console.info('[OZPROBE] server listen failed: ' + this.lastError);
      return false;
    }
    s.on('connect', (conn: socket.TCPSocketConnection) => {
      this.serveOne(conn);
    });
    s.on('error', (err: BusinessError) => {
      this.lastError = 'server ' + err.code.toString() + ' ' + err.message;
    });
    this.srv = s;
    this.listening = true;
    console.info('[OZPROBE] server listening 127.0.0.1:' + this.port.toString());
    return true;
  }

  stop(): void {
    const s = this.srv;
    this.srv = null;
    this.listening = false;
    if (s !== null) {
      try { s.off('connect'); } catch (err) { }
      try { s.close(); } catch (err) { }
    }
  }

  /** One request per connection; close once answered. */
  private serveOne(conn: socket.TCPSocketConnection): void {
    let buf: string = '';
    let answered: boolean = false;

    const reply = (status: string, body: string): void => {
      if (answered) { return; }
      answered = true;
      const payload: string = body;
      const head: string = 'HTTP/1.1 ' + status + '\r\n'
        + 'Content-Type: application/json; charset=utf-8\r\n'
        + 'Content-Length: ' + utf8Len(payload).toString() + '\r\n'
        + 'Connection: close\r\n\r\n';
      const opts: socket.TCPSendOptions = { data: head + payload };
      conn.send(opts).then(() => {
        try { conn.close(); } catch (err) { }
      }).catch((err: BusinessError) => {
        console.info('[OZPROBE] send failed ' + err.message);
      });
    };

    conn.on('message', (info: socket.SocketMessageInfo) => {
      try {
        const dec = new util.TextDecoder('utf-8');
        buf += dec.decodeToString(new Uint8Array(info.message));
      } catch (err) {
        return;
      }
      const sep: number = buf.indexOf('\r\n\r\n');
      if (sep < 0) {
        if (buf.length > 8192) { reply('431 Bad Request', '{"ok":false,"reason":"header too big"}'); }
        return;
      }
      const head: string = buf.substring(0, sep);
      const bodyText: string = buf.substring(sep + 4);
      const firstLine: string = head.split('\n')[0].trim();
      const parts: string[] = firstLine.split(' ');
      const method: string = parts.length > 0 ? parts[0] : '';
      const path: string = parts.length > 1 ? parts[1] : '';

      if (method === 'GET' && path === '/v1/caps') {
        let list: string = '';
        for (let i = 0; i < CAPS.length; i++) {
          if (i > 0) { list += ','; }
          list += '{"name":"' + CAPS[i].name + '","tier":' + CAPS[i].tier.toString()
            + ',"title":"' + jsonEscape(CAPS[i].title) + '"}';
        }
        reply('200 OK', '{"ok":true,"caps":[' + list + ']}');
        return;
      }

      if (method !== 'POST' || path !== '/v1/invoke') {
        reply('404 Not Found', '{"ok":false,"reason":"no such endpoint"}');
        return;
      }

      this.calls++;
      const token: string = headerValue(head, 'X-Oz-Token');
      const bundleHdr: string = headerValue(head, 'X-Oz-Bundle');
      const body: InvokeBody = this.parseBody(bodyText, bundleHdr);
      const verdict: Verdict = this.grant.authorize(token, body.cap, body.bundle);
      if (!verdict.ok) {
        this.grant.markResult(body.bundle, body.cap, false, verdict.reason);
        reply('200 OK', '{"ok":false,"code":' + verdict.code.toString()
          + ',"reason":"' + jsonEscape(verdict.reason) + '"}');
        return;
      }
      const args: Map<string, string> = new Map<string, string>();
      args.set('bundle', body.bundle);
      const cmd: string = this.grant.buildCommand(verdict.cmd, args);
      this.wire.exec(cmd, 15000).then((r: ExecResult) => {
        const text: string = (r.stdout + r.stderr).trim();
        const ok: boolean = r.code === 0 && text.length > 0;
        this.grant.markResult(body.bundle, body.cap, ok, 'code=' + r.code.toString());
        reply('200 OK', '{"ok":' + (ok ? 'true' : 'false') + ',"code":' + r.code.toString()
          + ',"costMs":' + r.costMs.toString() + ',"data":"' + jsonEscape(text) + '"}');
      }).catch((err: BusinessError) => {
        this.grant.markResult(body.bundle, body.cap, false, 'throw ' + err.message);
        reply('200 OK', '{"ok":false,"code":500,"reason":"' + jsonEscape(err.message) + '"}');
      });
    });
  }

  private parseBody(text: string, bundleHdr: string): InvokeBody {
    const out: InvokeBody = new InvokeBody();
    out.bundle = bundleHdr;
    try {
      const capAt: number = text.indexOf('"cap"');
      if (capAt >= 0) {
        const q1: number = text.indexOf('"', text.indexOf(':', capAt));
        const q2: number = text.indexOf('"', q1 + 1);
        if (q1 >= 0 && q2 > q1) { out.cap = text.substring(q1 + 1, q2); }
      }
      const bAt: number = text.indexOf('"bundle"');
      if (bAt >= 0) {
        const q1: number = text.indexOf('"', text.indexOf(':', bAt));
        const q2: number = text.indexOf('"', q1 + 1);
        if (q1 >= 0 && q2 > q1) { out.bundle = text.substring(q1 + 1, q2); }
      }
    } catch (err) {
      // leave defaults
    }
    return out;
  }

  recentAudit(n: number): AuditEntry[] {
    return this.grant.recent(n);
  }
}
