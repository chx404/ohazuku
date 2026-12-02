/**
 * OzGrant -- in-app authorization core.
 *
 * The device owner decides, per client app, which named capabilities it may
 * invoke. There is deliberately no "raw shell" capability: a third-party app
 * can only call things that appear in CAPS below and that the owner ticked.
 *
 * Everything is audited, everything is revocable, every token has a TTL and a
 * quota. Nothing here weakens the app sandbox silently: a client that was never
 * registered simply gets 403.
 */

export class Capability {
  name: string = '';
  tier: number = 0;      // 0 read-only, 1 controlled write, 2 device-only
  title: string = '';
  cmd: string = '';      // template; {arg} placeholders are validated
}

/** The only capabilities a third-party client may ever reach. */
export const CAPS: Capability[] = [
  { name: 'device.model', tier: 0, title: '机型', cmd: 'param get const.product.model' },
  { name: 'device.api', tier: 0, title: 'API 版本', cmd: 'param get const.ohos.apiversion' },
  { name: 'device.version', tier: 0, title: '系统版本', cmd: 'param get const.product.software.version' },
  { name: 'whoami', tier: 0, title: '执行身份', cmd: 'id' },
  { name: 'sa.list', tier: 0, title: '系统能力清单', cmd: 'hidumper -ls' },
  { name: 'proc.list', tier: 0, title: '进程列表', cmd: 'ps -ef' },
  { name: 'app.list', tier: 0, title: '应用清单', cmd: 'bm dump -a' },
  { name: 'app.detail', tier: 0, title: '应用详情', cmd: 'bm dump -n {bundle}' },
  { name: 'screen.capture', tier: 1, title: '截屏', cmd: 'snapshot_display -f /data/local/tmp/oz-{ts}.jpeg' },
  { name: 'app.start', tier: 1, title: '启动应用', cmd: 'aa start -b {bundle}' },
  { name: 'app.stop', tier: 1, title: '停止应用', cmd: 'aa force-stop {bundle}' }
];

export class Client {
  bundle: string = '';
  fingerprint: string = '';
  caps: string[] = [];
  token: string = '';
  ttlMs: number = 600000;      // 10 minutes
  quota: number = 200;
  used: number = 0;
  issuedAt: number = 0;
  revoked: boolean = false;
}

export class AuditEntry {
  ts: number = 0;
  bundle: string = '';
  cap: string = '';
  ok: boolean = false;
  note: string = '';
}

export class Verdict {
  ok: boolean = false;
  code: number = 0;
  reason: string = '';
  cmd: string = '';
}

function randHex(bytes: number): string {
  let s: string = '';
  for (let i = 0; i < bytes; i++) {
    const v: number = Math.floor(Math.random() * 256);
    s += (v < 16 ? '0' : '') + v.toString(16);
  }
  return s;
}

/** Only safe bundle identifiers reach a command line. */
function safeBundle(b: string): boolean {
  if (b.length === 0 || b.length > 128) { return false; }
  for (let i = 0; i < b.length; i++) {
    const c: string = b.charAt(i);
    const ok: boolean = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9') || c === '.' || c === '_';
    if (!ok) { return false; }
  }
  return true;
}

export function findCap(name: string): Capability | undefined {
  for (let i = 0; i < CAPS.length; i++) {
    if (CAPS[i].name === name) { return CAPS[i]; }
  }
  return undefined;
}

export class OzGrant {
  clients: Client[] = [];
  audit: AuditEntry[] = [];

  /** Owner approves a client app; token is minted here, not by the client. */
  approve(bundle: string, fingerprint: string, caps: string[]): Client | null {
    if (!safeBundle(bundle)) { return null; }
    const c: Client = new Client();
    c.bundle = bundle;
    c.fingerprint = fingerprint;
    c.caps = caps.slice();
    c.token = randHex(24);
    c.issuedAt = Date.now();
    c.used = 0;
    c.revoked = false;
    // replace any previous registration for the same bundle
    const next: Client[] = [];
    for (let i = 0; i < this.clients.length; i++) {
      if (this.clients[i].bundle !== bundle) { next.push(this.clients[i]); }
    }
    next.push(c);
    this.clients = next;
    this.note(bundle, '*', true, 'approved caps=' + caps.join(','));
    return c;
  }

  revoke(bundle: string): void {
    for (let i = 0; i < this.clients.length; i++) {
      if (this.clients[i].bundle === bundle) {
        this.clients[i].revoked = true;
      }
    }
    this.note(bundle, '*', true, 'revoked');
  }

  listClients(): Client[] {
    return this.clients;
  }

  private note(bundle: string, cap: string, ok: boolean, text: string): void {
    const e: AuditEntry = new AuditEntry();
    e.ts = Date.now();
    e.bundle = bundle;
    e.cap = cap;
    e.ok = ok;
    e.note = text;
    const next: AuditEntry[] = this.audit.slice();
    next.push(e);
    while (next.length > 200) { next.shift(); }
    this.audit = next;
  }

  recent(n: number): AuditEntry[] {
    const out: AuditEntry[] = [];
    const start: number = Math.max(0, this.audit.length - n);
    for (let i = this.audit.length - 1; i >= start; i--) { out.push(this.audit[i]); }
    return out;
  }

  /**
   * Decide whether this token may run this capability, and hand back the exact
   * command to run. Every rejection is audited too.
   */
  authorize(token: string, capName: string, bundle: string): Verdict {
    const v: Verdict = new Verdict();
    let client: Client | null = null;
    for (let i = 0; i < this.clients.length; i++) {
      if (this.clients[i].token === token) { client = this.clients[i]; break; }
    }
    if (client === null) {
      v.code = 401; v.reason = 'unknown token';
      this.note(bundle.length > 0 ? bundle : '?', capName, false, 'unknown token');
      return v;
    }
    if (client.revoked) {
      v.code = 403; v.reason = 'client revoked';
      this.note(client.bundle, capName, false, 'revoked');
      return v;
    }
    if (client.bundle !== bundle) {
      v.code = 403; v.reason = 'token bound to another bundle';
      this.note(client.bundle, capName, false, 'bundle mismatch: ' + bundle);
      return v;
    }
    if (Date.now() - client.issuedAt > client.ttlMs) {
      v.code = 401; v.reason = 'token expired';
      this.note(client.bundle, capName, false, 'expired');
      return v;
    }
    if (client.used >= client.quota) {
      v.code = 429; v.reason = 'quota exhausted';
      this.note(client.bundle, capName, false, 'quota');
      return v;
    }
    const cap: Capability | undefined = findCap(capName);
    if (cap === undefined) {
      v.code = 404; v.reason = 'no such capability';
      this.note(client.bundle, capName, false, 'unknown cap');
      return v;
    }
    if (cap.tier >= 2) {
      v.code = 403; v.reason = 'device-only capability';
      this.note(client.bundle, capName, false, 'tier2 blocked');
      return v;
    }
    let allowed: boolean = false;
    for (let i = 0; i < client.caps.length; i++) {
      if (client.caps[i] === capName) { allowed = true; break; }
    }
    if (!allowed) {
      v.code = 403; v.reason = 'capability not granted';
      this.note(client.bundle, capName, false, 'not granted');
      return v;
    }
    v.ok = true;
    v.code = 200;
    v.cmd = cap.cmd;
    client.used++;
    return v;
  }

  /** Fill {placeholders} and refuse anything that could break out of the command. */
  buildCommand(template: string, args: Map<string, string>): string {
    let out: string = template;
    args.forEach((value: string, key: string) => {
      let safe: string = '';
      if (key === 'bundle') {
        safe = safeBundle(value) ? value : '';
      } else if (key === 'ts') {
        safe = String(Date.now());
      } else {
        safe = '';
      }
      out = out.replace('{' + key + '}', safe);
    });
    return out;
  }

  markResult(bundle: string, cap: string, ok: boolean, note: string): void {
    this.note(bundle, cap, ok, note);
  }

  /** Serialise the registry so approvals survive an app restart. */
  dump(): string {
    return JSON.stringify(this.clients);
  }

  /** Restore a previously dumped registry; anything malformed is ignored. */
  restore(json: string): void {
    if (json.length === 0) { return; }
    try {
      const arr: Client[] = JSON.parse(json) as Client[];
      if (arr === null || arr === undefined) { return; }
      const out: Client[] = [];
      for (let i = 0; i < arr.length; i++) {
        const c: Client = arr[i];
        if (c === null || c === undefined) { continue; }
        if (c.bundle === undefined || c.bundle.length === 0) { continue; }
        if (c.token === undefined || c.token.length === 0) { continue; }
        out.push(c);
      }
      this.clients = out;
    } catch (err) {
      console.info('[OZPROBE] registry restore failed');
    }
  }
}
