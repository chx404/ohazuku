/**
 * Broker client for the watch app (R2 path).
 *
 * The watch cannot authorize its own key with the local hdcd (see
 * R1-情报档案-给GPT.md), so privileged work is delegated to the desktop
 * broker, which already holds an authorized hdc key.
 *
 * Flow: UDP broadcast "OZPING" -> broker replies with {http, token} -> HTTP.
 */
import { http } from '@kit.NetworkKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

export class ShellResult {
  code: number = 0;
  out: string = '';
  costMs: number = 0;
}

class DiscoveryReply {
  service: string = '';
  build: string = '';
  http: number = 0;
  token: string = '';
  state: string = '';
}

class PingReply {
  ok: boolean = false;
  build: string = '';
}

class LinkReply {
  state: string = '';
  target: string = '';
  lastEvent: string = '';
}

function escapeJson(s: string): string {
  let out: string = '';
  for (let i = 0; i < s.length; i++) {
    const c: string = s.charAt(i);
    if (c === '"') { out += '\\"'; }
    else if (c === '\\') { out += '\\\\'; }
    else { out += c; }
  }
  return out;
}

export class Broker {
  host: string = '';
  port: number = 0;
  token: string = '';
  lastError: string = '';

  isReady(): boolean {
    return this.host.length > 0 && this.port > 0;
  }

  address(): string {
    return this.host + ':' + this.port.toString();
  }

  /** Broadcast for the broker and adopt the first reply. */
  discover(timeoutMs: number): Promise<boolean> {
    this.lastError = '';
    return new Promise<boolean>((resolve: (ok: boolean) => void) => {
      const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
      let settled: boolean = false;
      const finish = (ok: boolean): void => {
        if (settled) { return; }
        settled = true;
        try { udp.close(); } catch (err) { }
        resolve(ok);
      };
      udp.on('message', (v: socket.SocketMessageInfo) => {
        try {
          const dec = new util.TextDecoder('utf-8');
          const txt: string = dec.decodeToString(new Uint8Array(v.message));
          const rep: DiscoveryReply = JSON.parse(txt) as DiscoveryReply;
          if (rep.service === 'ohazuku' && rep.http > 0) {
            this.host = v.remoteInfo.address;
            this.port = rep.http;
            this.token = rep.token;
            console.info('[OZPROBE] broker found ' + this.address());
            finish(true);
          }
        } catch (err) {
          // ignore foreign packets
        }
      });
      udp.on('error', (err: BusinessError) => {
        this.lastError = 'udp ' + err.message;
        finish(false);
      });
      const bindAddr: socket.NetAddress = { address: '0.0.0.0', port: 0 };
      udp.bind(bindAddr)
        .then(() => {
          const extra: socket.UDPExtraOptions = { broadcast: true };
          return udp.setExtraOptions(extra);
        })
        .then(() => {
          const sendOpts: socket.UDPSendOptions = {
            data: 'OZPING',
            address: { address: '255.255.255.255', port: 19731, family: 1 }
          };
          return udp.send(sendOpts);
        })
        .catch((err: BusinessError) => {
          this.lastError = 'udp ' + err.message;
          finish(false);
        });
      setTimeout(() => { finish(this.isReady()); }, timeoutMs);
    });
  }

  private url(path: string): string {
    return 'http://' + this.host + ':' + this.port.toString() + path;
  }

  private async call(path: string, method: http.RequestMethod, body: string): Promise<string> {
    const client = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: method,
        header: { 'Content-Type': 'application/json', 'X-Oz-Token': this.token },
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000,
        readTimeout: 20000
      };
      const res = await client.request(this.url(path), opts);
      if (res.responseCode !== 200) {
        this.lastError = 'http ' + res.responseCode.toString();
        return '';
      }
      return res.result as string;
    } catch (err) {
      const e = err as BusinessError;
      this.lastError = 'net ' + e.code.toString() + ' ' + e.message;
      return '';
    } finally {
      client.destroy();
    }
  }

  async ping(): Promise<boolean> {
    const txt: string = await this.call('/v1/ping', http.RequestMethod.GET, '');
    if (txt.length === 0) { return false; }
    try {
      const r: PingReply = JSON.parse(txt) as PingReply;
      return r.ok;
    } catch (err) {
      return false;
    }
  }

  async link(): Promise<string> {
    const txt: string = await this.call('/v1/link', http.RequestMethod.GET, '');
    if (txt.length === 0) { return this.lastError; }
    try {
      const r: LinkReply = JSON.parse(txt) as LinkReply;
      return r.state + '/' + r.lastEvent;
    } catch (err) {
      return 'parse error';
    }
  }

  async shell(cmd: string): Promise<ShellResult> {
    const body: string = '{"cmd":"' + escapeJson(cmd) + '"}';
    const txt: string = await this.call('/v1/shell', http.RequestMethod.POST, body);
    const r: ShellResult = new ShellResult();
    if (txt.length === 0) {
      r.code = 503;
      r.out = this.lastError;
      return r;
    }
    try {
      const parsed: ShellResult = JSON.parse(txt) as ShellResult;
      r.code = parsed.code;
      r.out = parsed.out;
      r.costMs = parsed.costMs;
      return r;
    } catch (err) {
      r.code = 500;
      r.out = 'parse error';
      return r;
    }
  }
}
