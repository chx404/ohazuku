/**
 * OHAZUKU -- KernelSU MIUIX-inspired console for HarmonyOS wearable.
 *
 * Visual language translated from upstream KernelSU MIUIX screens
 * (HomeMiuix, SuperUserMiuix, SettingsMiuix, SulogMiuix, StatusTagMiuix,
 * WarningCard) onto a round OLED watch: pure-black canvas, uniform MIUIX dark
 * card containers, active dark-green status hero with bottom-end clipped
 * CheckCircleOutline watermark, MIUIX warning/error status cards, and 6 vp
 * StatusTag badges.
 *
 * Two engineering notes that matter on this hardware:
 *   1. Render state lives in ONE reassigned object (`ui`). ArcSwiper caches its
 *      child pages, and per-field @State updates were not repainting them.
 *   2. The crown scrolls the current page; pages change by swipe (ArcSwiper),
 *      which is the pattern proven by the reference wearable project.
 *
 * Device-local authorization is handled by HdcWire and the HUKS identity in OzKey.
 */
import { ArcSwiper, ArcSwiperController, ArcDotIndicator, ArcDirection, LengthMetrics } from '@kit.ArkUI';
import { socket, http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { bundleManager, common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HdcWire, ExecResult } from '../core/HdcWire';
import { OzGrant, Client, AuditEntry, CAPS } from '../core/OzGrant';
import { OzServer } from '../core/OzServer';
import { CrownFocus } from '../core/CrownFocus';
import { PressTiltBox } from '../core/PressTilt';
import { crownScroll, setCrownScrollHeight } from '../core/WatchFeedback';

const LOOP_HOST: string = '127.0.0.1';

// MIUIX Dark display palette (aligned with upstream HomeMiuix / WarningCard / StatusTagMiuix; WCAG AA >= 4.5:1)
const MX_BG: string = '#000000';
const MX_CARD: string = '#1C1C1E';
const MX_CARD_HIGH: string = '#262629';
const MX_TEXT: string = '#E6E6EA';
const MX_SUB: string = '#A1A1A8';
const MX_DIM: string = '#94949C';
const MX_PRIMARY: string = '#2870E8';
const MX_PRIMARY_TEXT: string = '#68A6FF';
const MX_OK: string = '#36D167';
const MX_WARN: string = '#F5A623';
const MX_ERR: string = '#FF5252';

// HomeMiuix active hero + WarningCard dark container palettes
const MX_HERO_OK_BG: string = '#1A3825';
const MX_HERO_OK_SUB: string = '#B8E8C5';
const MX_HERO_OK_TAG_BG: string = '#315D3E';
const MX_HERO_OK_TAG_FG: string = '#B8E8C5';

const MX_WARN_BG: string = '#3E2F1B';
const MX_WARN_SUB: string = '#E5C287';
const MX_WARN_TAG_BG: string = '#543F22';
const MX_WARN_TAG_FG: string = '#FFD28A';

const MX_ERR_BG: string = '#310808';
const MX_ERR_SUB: string = '#F2A2A2';
const MX_ERR_TAG_BG: string = '#521414';
const MX_ERR_TAG_FG: string = '#FFB0B0';

class ThemePalette {
  canvasBg: string = MX_BG;
  cardBg: string = MX_CARD;
  cardHighBg: string = MX_CARD_HIGH;
  textFg: string = MX_TEXT;
  subFg: string = MX_SUB;
  dimFg: string = MX_DIM;
  primaryBg: string = MX_PRIMARY;
  primaryTextFg: string = MX_PRIMARY_TEXT;
  okFg: string = MX_OK;
  okSwitchBg: string = MX_OK;
  warnFg: string = MX_WARN;
  errFg: string = MX_ERR;
  heroOkBg: string = MX_HERO_OK_BG;
  heroOkFg: string = '#FFFFFF';
  heroOkSub: string = MX_HERO_OK_SUB;
  heroModeFg: string = '#E6F7EB';
  okTagBg: string = MX_HERO_OK_TAG_BG;
  okTagFg: string = MX_HERO_OK_TAG_FG;
  warnBg: string = MX_WARN_BG;
  warnSub: string = MX_WARN_SUB;
  warnTagBg: string = MX_WARN_TAG_BG;
  warnTagFg: string = MX_WARN_TAG_FG;
  errBg: string = MX_ERR_BG;
  errSub: string = MX_ERR_SUB;
  errTagBg: string = MX_ERR_TAG_BG;
  errTagFg: string = MX_ERR_TAG_FG;
  switchOffBg: string = '#39393E';
  dotIdle: string = '#66666C';
}

const DARK_THEME: ThemePalette = new ThemePalette();

function createLightTheme(): ThemePalette {
  const t: ThemePalette = new ThemePalette();
  // Upstream KernelSU MIUIX Light (HomeMiuix #DFFAE4/#164A29/#B8E8C5, WarningCard #FFF0DB/#F8E2E2; all WCAG AA >= 5.0:1)
  t.canvasBg = '#F4F5F7';
  t.cardBg = '#FFFFFF';
  t.cardHighBg = '#ECEEF2';
  t.textFg = '#141416';
  t.subFg = '#52545C';
  t.dimFg = '#626570';
  t.primaryBg = '#1F65DB';
  t.primaryTextFg = '#1554C0';
  t.okFg = '#157F37';
  t.okSwitchBg = '#28C058';
  t.warnFg = '#9A4F00';
  t.errFg = '#B81818';
  t.heroOkBg = '#DFFAE4';
  t.heroOkFg = '#0F381E';
  t.heroOkSub = '#1E5933';
  t.heroModeFg = '#164A29';
  t.okTagBg = '#B8E8C5';
  t.okTagFg = '#164A29';
  t.warnBg = '#FFF0DB';
  t.warnSub = '#7A4106';
  t.warnTagBg = '#FFE0B5';
  t.warnTagFg = '#7A3E00';
  t.errBg = '#F8E2E2';
  t.errSub = '#8C1D1D';
  t.errTagBg = '#F2C6C6';
  t.errTagFg = '#851414';
  t.switchOffBg = '#D4D7DF';
  t.dotIdle = '#818997';
  return t;
}

const LIGHT_THEME: ThemePalette = createLightTheme();

// Preserved palette aliases referenced by untouched baseline methods
const C_SUB: string = MX_SUB;
const C_DIM: string = MX_DIM;
const C_OK: string = MX_OK;
const C_WARN: string = MX_WARN;
const C_BAD: string = MX_ERR;

// MIUIX uniform card and badge geometry (watch scale)
const R_HERO: number = 18;
const R_CARD: number = 16;
const R_CTRL: number = 12;
const R_TAG: number = 6;
const CARD_GAP: number = 10;
const SLIDE_WIDTH: number = 0.76;
const SLIDE_BOTTOM_MARGIN: number = 18;
const SLIDE_FADE_LENGTH: number = 4;
const PORT_DIALOG_FOCUS_ID: string = 'oz-port-title';

const CAPS_READ: string[] = ['whoami', 'device.model', 'device.api', 'sa.list', 'app.list'];
const CAPS_WRITE: string[] = ['screen.capture', 'app.start', 'app.stop', 'app.detail'];
const AUDIT_PAGE: number = 2;
const AUDIT_ROW_LIMIT: number = 12;
const AUDIT_NOTES: string[] = [
  'revoked', 'unknown token', 'client revoked', 'token bound to another bundle',
  'expired', 'token expired', 'quota', 'quota exhausted', 'unknown cap', 'no such capability',
  'tier2 blocked', 'device-only capability', 'not granted', 'capability not granted'
];

function formatGateway(gwState: string): string {
  if (gwState.indexOf('on') === 0) {
    const colon: number = gwState.indexOf(':');
    const portPart: string = colon >= 0 ? gwState.substring(colon + 1).trim() : '';
    return portPart.length > 0 ? ('监听中 · ' + portPart) : '监听中';
  }
  if (gwState === 'fail') { return '启动失败'; }
  return '未启动';
}

function formatDiag(diag: string): string {
  if (diag === 'online') { return '在线运行'; }
  if (diag === 'scan') { return '扫描端口'; }
  if (diag === 'auth') { return '等待授权'; }
  if (diag === 'auth-fail') { return '认证失败'; }
  if (diag === 'no-port') { return '未发现端口'; }
  if (diag === 'throw') { return '连接异常'; }
  if (diag === 'auto') { return '自动接入'; }
  if (diag === 'resume') { return '恢复连接'; }
  if (diag === 'boot') { return '等待连接'; }
  return diag;
}

function formatBg(bgState: string): string {
  if (bgState === 'on') { return '已开启'; }
  if (bgState === 'off') { return '未开启'; }
  if (bgState.indexOf('denied') === 0) {
    const code: string = bgState.substring(6).trim();
    return code.length > 0 ? ('系统限制 (' + code + ')') : '系统限制';
  }
  return bgState;
}

function auditNoteLabel(sanitized: string): string {
  if (sanitized === 'approved') { return '已通过授权'; }
  if (sanitized === 'bundle mismatch' || sanitized === 'token bound to another bundle') { return '包名不匹配'; }
  if (sanitized === 'execution error') { return '执行异常'; }
  if (sanitized === 'revoked' || sanitized === 'client revoked') { return '授权已撤销'; }
  if (sanitized === 'unknown token') { return '未知凭证'; }
  if (sanitized === 'expired' || sanitized === 'token expired') { return '凭证已过期'; }
  if (sanitized === 'quota' || sanitized === 'quota exhausted') { return '配额已耗尽'; }
  if (sanitized === 'unknown cap' || sanitized === 'no such capability') { return '未定义能力'; }
  if (sanitized === 'tier2 blocked' || sanitized === 'device-only capability') { return '高危能力已拦截'; }
  if (sanitized === 'not granted' || sanitized === 'capability not granted') { return '能力未授权'; }
  if (sanitized === 'success') { return '调用成功'; }
  if (sanitized === 'failed') { return '调用失败'; }
  if (sanitized.startsWith('code=')) { return '返回码 ' + sanitized.substring(5); }
  return '未知状态';
}

/** Everything the view renders. Reassigned wholesale to force a repaint. */
class UI {
  headline: string = '未启用';
  subtitle: string = '点击输入 HDC 端口启用';
  heroKind: string = 'disabled';
  heroBg: string = MX_CARD;
  heroFg: string = MX_TEXT;
  heroSub: string = MX_SUB;
  heroTag: string = '';
  heroTagBg: string = MX_CARD_HIGH;
  heroTagFg: string = MX_SUB;
  heroSubTag: string = '只读模式';
  identity: string = '未连接';
  identityColor: string = MX_SUB;
  port: string = '未探测';
  portColor: string = MX_SUB;
  gateway: string = '未启动';
  gatewayColor: string = MX_SUB;
  busy: boolean = false;
  connected: boolean = false;
  autoEnabled: boolean = false;
  progress: string = '';
  diag: string = 'boot';
  diagLabel: string = '等待连接';
  manual: number = 0;
  authCount: string = '0';
  listedAuthCount: string = '0';
  allowWrite: boolean = false;
  bundleCount: string = '0';
  bg: string = 'off';
  bgLabel: string = '未开启';
  bgColor: string = MX_SUB;
  test: string = '未测试';
  testColor: string = MX_SUB;
  version: string = '-';
  lightTheme: boolean = false;
  canvasBg: string = MX_BG;
  cardBg: string = MX_CARD;
  cardHighBg: string = MX_CARD_HIGH;
  textFg: string = MX_TEXT;
  subFg: string = MX_SUB;
  dimFg: string = MX_DIM;
  primaryBg: string = MX_PRIMARY;
  primaryTextFg: string = MX_PRIMARY_TEXT;
  okFg: string = MX_OK;
  okSwitchBg: string = MX_OK;
  errFg: string = MX_ERR;
  heroModeFg: string = '#E6F7EB';
  okTagBg: string = MX_HERO_OK_TAG_BG;
  okTagFg: string = MX_HERO_OK_TAG_FG;
  errTagBg: string = MX_ERR_TAG_BG;
  errTagFg: string = MX_ERR_TAG_FG;
  switchOffBg: string = '#39393E';
  dotIdle: string = '#66666C';
}

/** One row of the SHELL-user list, derived in paint(). */
class AppRow {
  bundle: string = '';
  name: string = '';
  sub: string = '';
  initial: string = '';
  color: string = '#3482FF';
  authorized: boolean = false;
}

/** One row of the audit list, derived in paint(). */
class LogRow {
  key: string = '';
  time: string = '';
  title: string = '';
  note: string = '';
  ok: boolean = false;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(() => { resolve(); }, ms);
  });
}

function quickConnect(host: string, port: number, timeoutMs: number): Promise<boolean> {
  return new Promise<boolean>((resolve: (ok: boolean) => void) => {
    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    let settled: boolean = false;
    const done = async (ok: boolean): Promise<void> => {
      if (settled) { return; }
      settled = true;
      try { await tcp.close(); } catch (err) { }
      resolve(ok);
    };
    tcp.on('connect', () => { done(true); });
    tcp.on('error', () => { done(false); });
    const opts: socket.TCPConnectOptions = {
      address: { address: host, port: port, family: 1 },
      timeout: timeoutMs
    };
    tcp.connect(opts).catch(() => { done(false); });
    setTimeout(() => { done(false); }, timeoutMs + 150);
  });
}

function shortBundle(b: string): string {
  const at: number = b.lastIndexOf('.');
  if (at < 0 || at === b.length - 1) { return b; }
  return b.substring(at + 1);
}

function isDisplayBundle(bundle: string): boolean {
  return bundle.length >= 4 && bundle.length <= 128 && /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$/.test(bundle);
}

function hhmm(ts: number): string {
  const d: Date = new Date(ts);
  const h: string = d.getHours().toString();
  const m: string = d.getMinutes().toString();
  return (h.length < 2 ? '0' + h : h) + ':' + (m.length < 2 ? '0' + m : m);
}

/** Audit input can contain request fields and exception text. Only render known summaries. */
function auditNote(entry: AuditEntry): string {
  const note: string = entry.note;
  if (note.startsWith('approved caps=')) { return 'approved'; }
  if (note.startsWith('bundle mismatch:')) { return 'bundle mismatch'; }
  if (note.startsWith('throw ')) { return 'execution error'; }
  if (AUDIT_NOTES.indexOf(note) >= 0 || /^code=-?[0-9]{1,10}$/.test(note)) { return note; }
  return entry.ok ? 'success' : 'failed';
}

@Entry
@Component
struct Index {
  @State @Watch('refreshVisibleAudit') tab: number = 0;
  @State ui: UI = new UI();
  @State portText: string = '';
  @State portDialogOpen: boolean = false;
  @State activationSaving: boolean = false;
  @State activationError: string = '';
  @State appRows: AppRow[] = [];
  @State logRows: LogRow[] = [];
  @State slideBottomPadding: number = 27;

  private bundles: string[] = [];
  private displayBundles: Set<string> = new Set<string>();
  private auditKeys: WeakMap<AuditEntry, number> = new WeakMap<AuditEntry, number>();
  private nextAuditKey: number = 0;
  private auditPoll: number = -1;
  private lastAuditEntries: AuditEntry[] = [];
  private pager: ArcSwiperController = new ArcSwiperController();
  private crownFocus: CrownFocus = new CrownFocus();
  private portInputFocused: boolean = false;
  private wire: HdcWire = new HdcWire();
  private grant: OzGrant = new OzGrant();
  private server: OzServer | null = null;
  private gatewayStart: Promise<void> | null = null;
  private backgroundStarting: boolean = false;
  private backgroundStop: Promise<void> | null = null;
  private active: boolean = true;
  private disposed: boolean = false;
  private started: boolean = false;
  private attachTimer: number = -1;
  private connectionGeneration: number = 0;

  private autoEnabled: boolean = false;
  private connected: boolean = false;
  private busy: boolean = false;
  private port: number = 0;
  private manualPort: number = 0;
  private gwState: string = 'off';
  private headline: string = 'IDLE';
  private bigText: string = '点 RUN 连接 hdcd';
  private progress: string = '';
  private diag: string = 'boot';
  private allowWrite: boolean = false;
  private bgState: string = 'off';
  private testText: string = '未测试';
  private testColor: string = C_DIM;
  private appVersion: string = '-';
  private lightTheme: boolean = false;

  private s0: Scroller = new Scroller();
  private s1: Scroller = new Scroller();
  private s2: Scroller = new Scroller();
  private s3: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    this.disposed = false;
    this.loadAppVersion();
    this.loadTheme();
    this.loadActivation();
    this.loadGrant();
    this.paint();
    if (this.autoEnabled && !this.started) {
      this.attachTimer = setTimeout(() => {
        this.attachTimer = -1;
        if (!this.autoEnabled || this.started || !this.active || this.disposed) { return; }
        this.started = true;
        this.diag = 'auto';
        this.attach();
      }, 300);
    }
  }

  private loadTheme(): void {
    const p: preferences.Preferences | null = this.prefs();
    if (p === null) { return; }
    try {
      const v: number = p.getSync('oz.light', 0) as number;
      this.lightTheme = v === 1;
    } catch (err) { }
  }

  private setLightTheme(light: boolean): void {
    if (this.lightTheme === light) { return; }
    this.lightTheme = light;
    const p: preferences.Preferences | null = this.prefs();
    if (p !== null) {
      try {
        p.putSync('oz.light', this.lightTheme ? 1 : 0);
        p.flush();
      } catch (err) { }
    }
    this.paint();
  }

  private loadAppVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      const name: string = info.versionName ? info.versionName.trim() : '';
      const code: number = info.versionCode;
      if (name.length > 0 && code > 0) {
        this.appVersion = name + ' (' + code.toString() + ')';
      } else if (name.length > 0) {
        this.appVersion = name;
      } else if (code > 0) {
        this.appVersion = code.toString();
      } else {
        this.appVersion = '-';
      }
    } catch (err) {
      this.appVersion = '-';
    }
  }

  onPageShow(): void {
    this.active = true;
    this.refreshVisibleAudit();
    this.focusForeground();
    if (!this.autoEnabled || this.attachTimer !== -1) { return; }
    if (this.connected && !this.wire.isReady()) { this.releaseConnection(); }
    if (!this.connected) {
      if (this.busy) { return; }
      this.started = true;
      this.diag = 'resume';
      this.attach();
    } else {
      if (this.server === null) { this.startGateway(); }
      this.keepAlive();
    }
  }

  onPageHide(): void {
    this.active = false;
    this.syncAuditTimer();
    this.crownFocus.cancel();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.disposed = true;
    this.syncAuditTimer();
    this.crownFocus.cancel();
    this.cancelInitialAttach();
    this.started = false;
    this.releaseConnection();
    this.stopKeepAlive();
  }

  onBackPress(): boolean {
    if (this.portDialogOpen) {
      this.closePortDialog();
      return true;
    }
    if (this.tab > 0) {
      this.tab = 0;
      this.focusForeground();
      return true;
    }
    return false;
  }

  /** Snapshot all render state into a fresh object so the view rebuilds. */
  private paint(): void {
    const n: UI = new UI();
    const t: ThemePalette = this.lightTheme ? LIGHT_THEME : DARK_THEME;
    n.lightTheme = this.lightTheme;
    n.canvasBg = t.canvasBg;
    n.cardBg = t.cardBg;
    n.cardHighBg = t.cardHighBg;
    n.textFg = t.textFg;
    n.subFg = t.subFg;
    n.dimFg = t.dimFg;
    n.primaryBg = t.primaryBg;
    n.primaryTextFg = t.primaryTextFg;
    n.okFg = t.okFg;
    n.okSwitchBg = t.okSwitchBg;
    n.errFg = t.errFg;
    n.heroModeFg = t.heroModeFg;
    n.okTagBg = t.okTagBg;
    n.okTagFg = t.okTagFg;
    n.errTagBg = t.errTagBg;
    n.errTagFg = t.errTagFg;
    n.switchOffBg = t.switchOffBg;
    n.dotIdle = t.dotIdle;

    // Derive MIUIX hero visual presentation purely from baseline state fields.
    n.heroSubTag = this.allowWrite ? '读写模式' : '只读模式';
    if (!this.autoEnabled) {
      n.heroBg = t.cardBg;
      n.heroFg = t.textFg;
      n.heroSub = t.subFg;
    } else if (this.connected) {
      n.heroKind = 'ok';
      n.headline = '工作中';
      n.subtitle = 'uid=2000(shell) 已接入';
      n.heroBg = t.heroOkBg;
      n.heroFg = t.heroOkFg;
      n.heroSub = t.heroOkSub;
      n.heroTag = 'SHELL';
      n.heroTagBg = t.okTagBg;
      n.heroTagFg = t.okTagFg;
    } else if (this.busy) {
      n.heroKind = 'notice';
      if (this.diag === 'auth') {
        n.headline = '等待授权';
        n.subtitle = '弹窗出现请点击允许';
        n.heroTag = '认证中';
      } else {
        n.headline = '查找 hdcd';
        n.subtitle = this.progress.length > 0 ? ('已扫描 ' + this.progress + ' 个端口') : '正在探测本地调试端口';
        n.heroTag = '扫描中';
      }
      n.heroBg = t.warnBg;
      n.heroFg = t.warnFg;
      n.heroSub = t.warnSub;
      n.heroTagBg = t.warnTagBg;
      n.heroTagFg = t.warnTagFg;
    } else if (this.headline === 'TAP ALLOW') {
      n.heroKind = 'notice';
      n.headline = '请允许调试';
      n.subtitle = this.bigText.length > 0 ? this.bigText : '弹窗出现请点击允许';
      n.heroBg = t.warnBg;
      n.heroFg = t.warnFg;
      n.heroSub = t.warnSub;
      n.heroTag = '待确认';
      n.heroTagBg = t.warnTagBg;
      n.heroTagFg = t.warnTagFg;
    } else if (this.diag === 'no-port' || this.diag === 'auth-fail' || this.diag === 'throw') {
      n.heroKind = 'error';
      if (this.diag === 'no-port') {
        n.headline = '未发现服务';
        n.subtitle = '端口未监听 · 点击重试';
        n.heroTag = '离线';
      } else if (this.diag === 'auth-fail') {
        n.headline = '认证失败';
        n.subtitle = '调试认证未通过 · 点击重试';
        n.heroTag = '失败';
      } else {
        n.headline = '连接异常';
        n.subtitle = '接入失败 · 点击重试';
        n.heroTag = '异常';
      }
      n.heroBg = t.errBg;
      n.heroFg = t.errFg;
      n.heroSub = t.errSub;
      n.heroTagBg = t.errTagBg;
      n.heroTagFg = t.errTagFg;
    } else {
      n.heroKind = 'idle';
      n.headline = '未连接';
      n.subtitle = '点击输入 HDC 端口重试';
      n.heroBg = t.cardBg;
      n.heroFg = t.textFg;
      n.heroSub = t.subFg;
    }

    n.identity = this.connected ? 'uid=2000(shell)' : '未连接';
    n.identityColor = this.connected ? t.okFg : t.subFg;
    n.port = this.port > 0 ? this.port.toString() : '未探测';
    n.portColor = this.port > 0 ? t.textFg : t.subFg;
    n.gateway = formatGateway(this.gwState);
    n.gatewayColor = this.gwState.indexOf('on') === 0 ? t.okFg : (this.gwState === 'fail' ? t.errFg : t.subFg);
    n.busy = this.busy;
    n.connected = this.connected;
    n.autoEnabled = this.autoEnabled;
    n.progress = this.progress;
    n.diag = this.diag;
    n.diagLabel = this.autoEnabled ? formatDiag(this.diag) : '未启用';
    n.manual = this.manualPort;
    n.allowWrite = this.allowWrite;
    n.bg = this.bgState;
    n.bgLabel = formatBg(this.bgState);
    n.bgColor = this.bgState === 'on' ? t.okFg : (this.bgState === 'off' ? t.subFg : t.warnFg);
    n.test = this.testText;
    if (this.testColor === C_OK) { n.testColor = t.okFg; }
    else if (this.testColor === C_BAD) { n.testColor = t.errFg; }
    else if (this.testColor === C_WARN) { n.testColor = t.warnFg; }
    else { n.testColor = t.subFg; }
    n.version = this.appVersion;

    const granted: Set<string> = new Set<string>();
    const clients: Client[] = this.grant.listClients();
    for (let i = 0; i < clients.length; i++) {
      const c: Client = clients[i];
      if (!c.revoked && typeof c.bundle === 'string' && c.bundle.length > 0) { granted.add(c.bundle); }
    }
    n.authCount = granted.size.toString();
    const appsChanged: boolean = this.projectApps(n, granted);
    this.refreshAudit(appsChanged);
    this.ui = n;
  }

  private projectApps(ui: UI, granted: Set<string>): boolean {
    const apps: AppRow[] = [];
    const seen: Set<string> = new Set<string>();
    let listedGrants: number = 0;
    let changed: boolean = false;
    for (let i = 0; i < this.bundles.length; i++) {
      const b: string = this.bundles[i];
      if (seen.has(b) || !isDisplayBundle(b)) { continue; }
      seen.add(b);
      const authorized: boolean = granted.has(b);
      if (authorized) { listedGrants++; }
      const old: AppRow | undefined = this.appRows[apps.length];
      if (old !== undefined && old.bundle === b && old.authorized === authorized) {
        apps.push(old);
        continue;
      }
      const r: AppRow = new AppRow();
      r.bundle = b;
      r.name = shortBundle(b);
      r.authorized = authorized;
      r.sub = b;
      r.initial = this.initial(b);
      r.color = this.avatarColor(b);
      apps.push(r);
      changed = true;
    }
    changed = changed || apps.length !== this.appRows.length;
    if (changed) {
      this.displayBundles = seen;
      this.appRows = apps;
    }
    ui.bundleCount = apps.length.toString();
    ui.listedAuthCount = listedGrants.toString();
    return changed;
  }

  private projectAudit(recent: AuditEntry[]): void {
    const logs: LogRow[] = [];
    const seen: Set<AuditEntry> = new Set<AuditEntry>();
    let changed: boolean = false;
    for (let i = 0; i < recent.length; i++) {
      const e: AuditEntry = recent[i];
      if (seen.has(e)) { continue; }
      seen.add(e);
      let id: number | undefined = this.auditKeys.get(e);
      if (id === undefined) {
        id = this.nextAuditKey++;
        this.auditKeys.set(e, id);
      }
      const known: boolean = this.displayBundles.has(e.bundle);
      const key: string = id.toString() + (known ? '#known' : '#unknown');
      const old: LogRow | undefined = this.logRows[logs.length];
      if (old !== undefined && old.key === key) {
        logs.push(old);
        continue;
      }
      const bundle: string = known ? shortBundle(e.bundle) : '未知应用';
      const cap: string = e.cap === '*' || CAPS.some((c) => c.name === e.cap) ? e.cap : '未知能力';
      const l: LogRow = new LogRow();
      l.key = key;
      l.time = hhmm(e.ts);
      l.title = bundle + ' · ' + cap;
      l.note = auditNote(e);
      l.ok = e.ok;
      logs.push(l);
      changed = true;
    }
    if (changed || logs.length !== this.logRows.length) { this.logRows = logs; }
  }

  private refreshVisibleAudit(): void {
    this.syncAuditTimer();
    if (this.active && this.tab === AUDIT_PAGE) { this.refreshAudit(); }
  }

  private syncAuditTimer(): void {
    const shouldPoll: boolean = this.active && this.tab === AUDIT_PAGE;
    if (shouldPoll && this.auditPoll === -1) {
      this.auditPoll = setInterval(() => { this.pollAuditIfChanged(); }, 1500);
    } else if (!shouldPoll && this.auditPoll !== -1) {
      clearInterval(this.auditPoll);
      this.auditPoll = -1;
    }
  }

  private pollAuditIfChanged(): void {
    if (!this.active || this.tab !== AUDIT_PAGE) {
      this.syncAuditTimer();
      return;
    }
    this.refreshAudit();
  }

  private refreshAudit(appsChanged: boolean = false): void {
    const recent: AuditEntry[] = this.grant.recent(AUDIT_ROW_LIMIT);
    let changed: boolean = appsChanged || recent.length !== this.lastAuditEntries.length;
    for (let i = 0; !changed && i < recent.length; i++) {
      changed = recent[i] !== this.lastAuditEntries[i];
    }
    if (changed) {
      this.lastAuditEntries = recent;
      this.projectAudit(recent);
    }
  }

  private scrollerFor(index: number): Scroller {
    if (index === 0) { return this.s0; }
    if (index === 1) { return this.s1; }
    if (index === 2) { return this.s2; }
    return this.s3;
  }

  private focusForeground(): void {
    const index: number = this.tab;
    const modal: boolean = this.portDialogOpen;
    this.crownFocus.request(() => {
      this.getUIContext().getFocusController().requestFocus(modal ? PORT_DIALOG_FOCUS_ID : 'oz-slide-' + index);
    }, () => this.active && this.portDialogOpen === modal && (modal ? !this.portInputFocused : this.tab === index));
  }

  private scrollWithCrown(event: CrownEvent, index: number): void {
    if (!this.active || this.portDialogOpen || this.tab !== index) {
      event.stopPropagation();
      return;
    }
    crownScroll(event, this.scrollerFor(index));
  }

  private resizeSlidePadding(viewportWidth: number): void {
    if (!Number.isFinite(viewportWidth) || viewportWidth <= 0) { return; }
    // The final card must clear the circle where the sides of the slide meet the watch face.
    const chordInset: number = Math.ceil(viewportWidth / 2 * (1 - Math.sqrt(1 - SLIDE_WIDTH * SLIDE_WIDTH)));
    this.slideBottomPadding = Math.max(24, chordInset + SLIDE_FADE_LENGTH - SLIDE_BOTTOM_MARGIN);
  }

  private pressOverlay(): string {
    return this.ui.lightTheme ? '#08000000' : '#05FFFFFF';
  }

  private prefs(): preferences.Preferences | null {
    try {
      const ctx = this.getUIContext().getHostContext();
      if (ctx === null || ctx === undefined) { return null; }
      return preferences.getPreferencesSync(ctx, { name: 'oz' });
    } catch (err) {
      return null;
    }
  }

  private loadActivation(): void {
    this.autoEnabled = false;
    this.manualPort = 0;
    this.portText = '';
    const p: preferences.Preferences | null = this.prefs();
    if (p === null) { return; }
    try {
      const v: number = p.getSync('oz.port', 0) as number;
      if (Number.isInteger(v) && v >= 1024 && v <= 65535) {
        this.manualPort = v;
        this.portText = v.toString();
      }
      this.autoEnabled = p.getSync('oz.enabled', 0) === 1;
    } catch (err) { }
  }

  private async saveActivation(enabled: boolean, port: number): Promise<boolean> {
    const p: preferences.Preferences | null = this.prefs();
    if (p === null) { return false; }
    try {
      p.putSync('oz.port', port);
      p.putSync('oz.enabled', enabled ? 1 : 0);
      await p.flush();
      return true;
    } catch (err) {
      // Restore the in-memory Preferences values as well if the write fails.
      try {
        p.putSync('oz.port', this.manualPort);
        p.putSync('oz.enabled', this.autoEnabled ? 1 : 0);
        await p.flush();
      } catch (rollbackError) { }
      return false;
    }
  }

  private openPortDialog(): void {
    if (this.busy || this.activationSaving) { return; }
    this.portText = this.manualPort > 0 ? this.manualPort.toString() : '';
    this.activationError = '';
    this.portDialogOpen = true;
    this.focusForeground();
  }

  private closePortDialog(): void {
    this.portDialogOpen = false;
    this.portInputFocused = false;
    this.activationError = '';
    if (this.active) { this.focusForeground(); }
  }

  private async submitPort(): Promise<void> {
    if (!this.portDialogOpen || this.activationSaving) { return; }
    const input: string = this.portText.trim();
    const port: number = Number(input);
    if (!/^[0-9]+$/.test(input) || !Number.isInteger(port) || port < 1024 || port > 65535) {
      this.activationError = '请输入 1024–65535 的端口号';
      return;
    }
    this.activationSaving = true;
    const saved: boolean = await this.saveActivation(true, port);
    this.activationSaving = false;
    if (!saved) {
      this.activationError = '保存失败，请重试';
      return;
    }
    this.manualPort = port;
    this.portText = port.toString();
    this.autoEnabled = true;
    this.started = true;
    this.cancelInitialAttach();
    this.closePortDialog();
    this.paint();
    this.attach();
  }

  private async disableAutoEnable(): Promise<void> {
    if (!this.autoEnabled || this.activationSaving) { return; }
    this.activationError = '';
    this.activationSaving = true;
    const saved: boolean = await this.saveActivation(false, this.manualPort);
    this.activationSaving = false;
    if (!saved) {
      this.activationError = '停用失败，请重试';
      return;
    }
    this.autoEnabled = false;
    this.started = false;
    this.cancelInitialAttach();
    this.releaseConnection();
    this.stopKeepAlive();
    this.diag = 'boot';
    this.bundles = [];
    this.paint();
  }

  private cancelInitialAttach(): void {
    if (this.attachTimer === -1) { return; }
    clearTimeout(this.attachTimer);
    this.attachTimer = -1;
  }

  private releaseConnection(): void {
    this.connectionGeneration++;
    this.connected = false;
    this.busy = false;
    this.port = 0;
    this.gwState = 'off';
    if (this.server !== null) {
      this.server.stop();
      this.server = null;
    }
    this.wire.close();
    this.wire = new HdcWire();
  }

  private saveGrant(): void {
    const p: preferences.Preferences | null = this.prefs();
    if (p === null) { return; }
    try {
      p.putSync('oz.clients', this.grant.dump());
      p.putSync('oz.write', this.allowWrite ? 1 : 0);
      p.flush();
    } catch (err) { }
  }

  private loadGrant(): void {
    const p: preferences.Preferences | null = this.prefs();
    if (p === null) { return; }
    try {
      const j: string = p.getSync('oz.clients', '') as string;
      this.grant.restore(j);
      const w: number = p.getSync('oz.write', 0) as number;
      this.allowWrite = w === 1;
      console.info('[OZPROBE] registry restored clients='
        + this.grant.listClients().length.toString());
    } catch (err) { }
  }

  /** Ask the system for a continuous task; wearables often refuse this. */
  private async keepAlive(): Promise<void> {
    if (this.backgroundStop !== null) { await this.backgroundStop; }
    if (!this.autoEnabled || !this.connected || this.backgroundStarting || this.bgState === 'on') { return; }
    this.backgroundStarting = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: 'com.ohazuku.probe', abilityName: 'EntryAbility' }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      if (!this.autoEnabled || !this.connected) { return; }
      await backgroundTaskManager.startBackgroundRunning(
        ctx, backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
      this.bgState = 'on';
    } catch (err) {
      const e = err as BusinessError;
      this.bgState = typeof e.code === 'number' ? 'denied ' + e.code.toString() : 'denied';
    } finally {
      this.backgroundStarting = false;
      if (!this.autoEnabled || this.disposed) { await this.stopKeepAlive(); }
      console.info('[OZPROBE] keepAlive ' + this.bgState);
      this.paint();
    }
  }

  private async stopKeepAlive(): Promise<void> {
    const running: boolean = this.bgState === 'on';
    this.bgState = 'off';
    if (!running) { return; }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.backgroundStop = backgroundTaskManager.stopBackgroundRunning(ctx).catch(() => {});
      await this.backgroundStop;
    } catch (err) {
    } finally {
      this.backgroundStop = null;
    }
  }

  private async callGateway(token: string, bundle: string, cap: string): Promise<string> {
    const client = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'X-Oz-Token': token,
          'X-Oz-Bundle': bundle
        },
        extraData: '{"cap":"' + cap + '","bundle":"' + bundle + '"}',
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 4000,
        readTimeout: 15000
      };
      const res = await client.request('http://127.0.0.1:19750/v1/invoke', opts);
      return res.result as string;
    } catch (err) {
      const e = err as BusinessError;
      return 'ERR ' + e.code.toString() + ' ' + e.message;
    } finally {
      client.destroy();
    }
  }

  /** End-to-end self check: authorised client works, hijacked token is denied. */
  private async selfTest(): Promise<void> {
    const list: Client[] = this.grant.listClients();
    let target: Client | null = null;
    for (let i = 0; i < list.length; i++) {
      if (!list[i].revoked) { target = list[i]; break; }
    }
    if (target === null) {
      this.testText = '先授权一个应用';
      this.testColor = C_WARN;
      this.paint();
      return;
    }
    this.testText = '测试中…';
    this.testColor = C_SUB;
    this.paint();

    const good: string = await this.callGateway(target.token, target.bundle, 'whoami');
    const bad: string = await this.callGateway(target.token, 'com.attacker.probe', 'whoami');
    const goodOk: boolean = good.indexOf('"ok":true') >= 0;
    const badDenied: boolean = bad.indexOf('403') >= 0;

    this.testText = (goodOk ? '本人通过' : '本人失败') + ' · '
      + (badDenied ? '他人被拒' : '越权未拦');
    this.testColor = (goodOk && badDenied) ? C_OK : C_BAD;
    console.info('[OZPROBE] selftest accepted=' + goodOk.toString()
      + ' mismatchedBundleDenied=' + badDenied.toString());
    this.paint();
  }

  // ---------------------------------------------------------------- pipeline

  private async attach(): Promise<void> {
    if (!this.autoEnabled || this.disposed || this.busy || this.connected) { return; }
    const generation: number = this.connectionGeneration;
    this.busy = true;
    this.headline = 'SCAN';
    this.bigText = '查找 hdcd';
    this.port = 0;
    this.progress = '';
    this.diag = 'scan';
    this.paint();
    try {
      await this.doAttach(generation);
    } catch (err) {
      if (generation === this.connectionGeneration) {
        this.headline = 'ERROR';
        this.bigText = '连接过程发生错误';
        this.diag = 'throw';
      }
    } finally {
      if (generation === this.connectionGeneration) {
        this.busy = false;
        this.paint();
      }
    }
  }

  private async doAttach(generation: number): Promise<void> {
    const wire: HdcWire = this.wire;
    const known: number[] = [43249, 38037, 42049, 39037];
    const candidates: number[] = [];
    if (this.manualPort > 0) { candidates.push(this.manualPort); }
    for (let i = 0; i < known.length; i++) {
      if (candidates.indexOf(known[i]) < 0) { candidates.push(known[i]); }
    }
    let port: number = 0;
    for (let i = 0; i < candidates.length && port === 0; i++) {
      if (await quickConnect(LOOP_HOST, candidates[i], 300)) { port = candidates[i]; }
      if (generation !== this.connectionGeneration) { return; }
    }
    if (port === 0) {
      const lo: number = 32768;
      const hi: number = 61000;
      const batch: number = 128;
      const scanStart: number = Date.now();
      let scanned: number = 0;
      for (let base = lo; base <= hi && port === 0; base += batch) {
        if (Date.now() - scanStart > 25000) { break; }
        const tasks: Promise<boolean>[] = [];
        const ports: number[] = [];
        const end: number = Math.min(base + batch, hi);
        for (let p = base; p < end; p++) {
          ports.push(p);
          tasks.push(quickConnect(LOOP_HOST, p, 60));
        }
        const results: Promise<boolean>[] = tasks;
        const done: boolean[] = await Promise.all(results);
        if (generation !== this.connectionGeneration) { return; }
        for (let k = 0; k < done.length; k++) {
          if (done[k]) { port = ports[k]; break; }
        }
        scanned += batch;
        this.progress = scanned.toString();
        if (scanned % 512 === 0) {
          this.paint();
          await sleep(0);
          if (generation !== this.connectionGeneration) { return; }
        }
      }
    }

    if (port <= 0) {
      this.headline = 'NO PORT';
      this.bigText = 'hdcd 未监听';
      this.diag = 'no-port';
      return;
    }
    this.port = port;
    this.headline = 'AUTH';
    this.bigText = '弹窗出现请点允许';
    this.diag = 'auth';
    this.paint();

    let ok: boolean = false;
    try {
      ok = await wire.connect(LOOP_HOST, port);
    } catch (err) {
      console.info('[OZPROBE] connect threw');
    }
    if (generation !== this.connectionGeneration) {
      wire.close();
      return;
    }
    if (!ok) {
      this.headline = wire.promptPending ? 'TAP ALLOW' : 'AUTH FAIL';
      this.bigText = wire.promptPending ? '弹窗出现请点击允许' : '调试认证未通过';
      this.diag = 'auth-fail';
      return;
    }

    this.connected = true;
    this.headline = 'SHELL OK';
    this.bigText = 'uid=2000(shell)';
    this.diag = 'online';
    this.paint();

    await this.loadBundles(wire, generation);
    if (generation !== this.connectionGeneration) { return; }
    await this.startGateway();
    if (generation !== this.connectionGeneration) { return; }
    await this.keepAlive();
    this.paint();
  }

  private async loadBundles(wire: HdcWire, generation: number): Promise<void> {
    const r: ExecResult = await wire.exec('bm dump -a', 20000);
    if (generation !== this.connectionGeneration) { return; }
    const lines: string[] = r.stdout.split('\n');
    const out: string[] = [];
    for (let i = 0; i < lines.length; i++) {
      const t: string = lines[i].trim();
      if (t.length < 4 || t.length > 128) { continue; }
      if (t.indexOf('.') < 0 || t.indexOf(':') >= 0 || t.indexOf(' ') >= 0) { continue; }
      if (out.indexOf(t) >= 0) { continue; }
      out.push(t);
      if (out.length >= 40) { break; }
    }
    out.sort();
    this.bundles = out;
    console.info('[OZPROBE] bm dump: code=' + r.code.toString()
      + ' chars=' + r.stdout.length.toString()
      + ' bundles=' + out.length.toString());
  }

  private async startGateway(): Promise<void> {
    if (this.gatewayStart !== null) { await this.gatewayStart; }
    if (!this.connected || this.server !== null || this.gatewayStart !== null) { return; }
    this.gatewayStart = this.openGateway();
    try {
      await this.gatewayStart;
    } finally {
      this.gatewayStart = null;
    }
  }

  private async openGateway(): Promise<void> {
    const generation: number = this.connectionGeneration;
    const srv: OzServer = new OzServer(this.grant, this.wire, 19750);
    let ok: boolean = false;
    try { ok = await srv.start(); } catch (err) { }
    if (generation !== this.connectionGeneration || !ok) { srv.stop(); }
    if (generation !== this.connectionGeneration) { return; }
    this.server = ok ? srv : null;
    this.gwState = ok ? 'on : 19750' : 'fail';
    this.paint();
  }

  // ---------------------------------------------------------------- grant

  private initial(bundle: string): string {
    const s: string = shortBundle(bundle);
    return s.length === 0 ? '?' : s.charAt(0).toUpperCase();
  }

  private avatarColor(bundle: string): string {
    let h: number = 0;
    for (let i = 0; i < bundle.length; i++) {
      h = (h * 31 + bundle.charCodeAt(i)) % 100000;
    }
    const palette: string[] = ['#4F8EF7', '#A855F7', '#22D3EE', '#F59E0B', '#34D399', '#F472B6'];
    return palette[h % palette.length];
  }

  private capsFor(write: boolean): string[] {
    const out: string[] = [];
    for (let i = 0; i < CAPS_READ.length; i++) { out.push(CAPS_READ[i]); }
    if (write) {
      for (let i = 0; i < CAPS_WRITE.length; i++) { out.push(CAPS_WRITE[i]); }
    }
    return out;
  }

  private isAuthorized(bundle: string): boolean {
    const list: Client[] = this.grant.listClients();
    for (let i = 0; i < list.length; i++) {
      if (list[i].bundle === bundle && !list[i].revoked) { return true; }
    }
    return false;
  }

  private toggleApp(bundle: string): void {
    if (this.isAuthorized(bundle)) {
      this.grant.revoke(bundle);
      console.info('[OZPROBE] grant revoked');
    } else {
      const c: Client | null = this.grant.approve(bundle, 'watch-owner', this.capsFor(this.allowWrite));
      if (c !== null) {
        console.info('[OZPROBE] grant approved');
      }
    }
    this.saveGrant();
    this.paint();
  }

  private toggleWrite(): void {
    this.allowWrite = !this.allowWrite;
    const list: Client[] = this.grant.listClients();
    const keep: string[] = [];
    for (let i = 0; i < list.length; i++) {
      if (!list[i].revoked) { keep.push(list[i].bundle); }
    }
    for (let i = 0; i < keep.length; i++) {
      this.grant.approve(keep[i], 'watch-owner', this.capsFor(this.allowWrite));
    }
    this.saveGrant();
    this.paint();
  }

  // ---------------------------------------------------------------- pages

  @Builder
  inactiveHero() {
    Row({ space: 10 }) {
      if (this.ui.busy) {
        LoadingProgress()
          .width(22)
          .height(22)
          .color(this.ui.heroFg)
      } else {
        Image($r('app.media.ic_error_outline'))
          .width(22)
          .height(22)
          .fillColor(this.ui.heroFg)
      }

      Column({ space: 3 }) {
        Row({ space: 5 }) {
          Text(this.ui.headline)
            .fontSize(15)
            .fontWeight(550)
            .fontColor(this.ui.heroFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (this.ui.heroTag.length > 0) {
            Text(this.ui.heroTag)
              .fontSize(9.5)
              .fontWeight(750)
              .fontColor(this.ui.heroTagFg)
              .backgroundColor(this.ui.heroTagBg)
              .borderRadius(R_TAG)
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .flexShrink(0)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(this.ui.subtitle)
          .fontSize(10.5)
          .fontColor(this.ui.heroSub)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .borderRadius(R_HERO)
    .backgroundColor(this.ui.heroBg)
  }

  @Builder
  writeSwitchRow(onTouch: (event: TouchEvent) => void) {
    Row({ space: 8 }) {
      Image($r('app.media.ic_shield'))
        .width(17)
        .height(17)
        .fillColor(this.ui.allowWrite ? this.ui.primaryBg : this.ui.textFg)

      Column({ space: 1 }) {
        Text('写入类能力')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ui.textFg)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.ui.allowWrite ? '含截屏与启停' : '仅开放只读')
          .fontSize(10.5)
          .fontColor(this.ui.subFg)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: this.ui.allowWrite })
        .selectedColor(this.ui.primaryBg)
        .switchPointColor('#FFFFFF')
        .switchStyle({ unselectedColor: this.ui.switchOffBg })
        .accessibilityText(this.ui.allowWrite ? '关闭写入类能力' : '开启写入类能力')
        .accessibilityDescription('控制已授权应用是否可使用截屏与启停应用等写入类能力')
        .onTouch(onTouch)
        .onChange((on: boolean) => {
          if (on !== this.ui.allowWrite) { this.toggleWrite(); }
        })
    }
    .width('100%')
    .padding({ left: 12, right: 10, top: 10, bottom: 10 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  appAuthorizationRow(row: RepeatItem<AppRow>, onTouch: (event: TouchEvent) => void) {
    Row({ space: 8 }) {
      Stack() {
        Text(row.item.initial)
          .fontSize(12)
          .fontColor('#141416')
          .fontWeight(FontWeight.Bold)
      }
      .width(28)
      .height(28)
      .borderRadius(8)
      .backgroundColor(row.item.color)

      Column({ space: 2 }) {
        Row({ space: 4 }) {
          Text(row.item.name)
            .fontSize(12)
            .fontWeight(550)
            .fontColor(this.ui.textFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (row.item.authorized) {
            Text('SHELL')
              .fontSize(9.5)
              .fontWeight(750)
              .fontColor(this.ui.okTagFg)
              .backgroundColor(this.ui.okTagBg)
              .borderRadius(R_TAG)
              .padding({ left: 4, right: 4, top: 1.5, bottom: 1.5 })
              .flexShrink(0)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(row.item.sub)
          .fontSize(10.5)
          .fontColor(this.ui.subFg)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: row.item.authorized })
        .selectedColor(this.ui.okSwitchBg)
        .switchPointColor('#FFFFFF')
        .switchStyle({ unselectedColor: this.ui.switchOffBg })
        .accessibilityText((row.item.authorized ? '撤销授权 ' : '授权 ') + row.item.name)
        .accessibilityDescription(row.item.bundle)
        .onTouch(onTouch)
        .onChange((on: boolean) => {
          if (on !== this.isAuthorized(row.item.bundle)) { this.toggleApp(row.item.bundle); }
        })
    }
    .width('100%')
    .padding({ left: 10, right: 9, top: 9, bottom: 9 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  auditRefreshPill() {
    Text('最近 ' + this.logRows.length.toString() + ' 条')
      .fontSize(10)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.ui.textFg)
      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
      .borderRadius(R_TAG)
      .backgroundColor(this.ui.cardHighBg)
  }

  @Builder
  themeButton(light: boolean) {
    Button(light ? '白色' : '黑色', { type: ButtonType.Normal })
      .stateEffect(false)
      .fontSize(11)
      .fontWeight(this.ui.lightTheme === light ? FontWeight.Bold : FontWeight.Medium)
      .width('100%')
      .height(32)
      .padding({ left: 6, right: 6, top: 4, bottom: 4 })
      .borderRadius(9)
      .backgroundColor(this.ui.lightTheme === light ? this.ui.primaryBg : '#00000000')
      .fontColor(this.ui.lightTheme === light ? '#FFFFFF' : this.ui.subFg)
      .accessibilityText((this.ui.lightTheme === light ? '' : '选择') + (light ? '白色主题' : '黑色主题')
        + (this.ui.lightTheme === light ? '，当前已选中' : ''))
      .onClick(() => { this.setLightTheme(light); })
  }

  @Builder
  settingsPortRow() {
    Row({ space: 9 }) {
      Image($r('app.media.ic_port'))
        .width(16)
        .height(16)
        .fillColor(this.ui.textFg)
      Column({ space: 2 }) {
        Text('HDC 端口')
          .fontSize(11.5)
          .fontWeight(550)
          .fontColor(this.ui.textFg)
        Text(this.ui.manual > 0 ? this.ui.manual.toString() : '未设置')
          .fontSize(10.5)
          .fontColor(this.ui.subFg)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(17)
        .fontColor(this.ui.dimFg)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  settingsDisableRow() {
    Row({ space: 9 }) {
      Image($r('app.media.ic_error_outline'))
        .width(16)
        .height(16)
        .fillColor(this.ui.errFg)
      Column({ space: 2 }) {
        Text('停用自动启用')
          .fontSize(11.5)
          .fontWeight(550)
          .fontColor(this.ui.errFg)
        Text(this.activationError.length > 0 && !this.portDialogOpen ? this.activationError : '关闭服务与自动重连')
          .fontSize(10.5)
          .fontColor(this.ui.subFg)
      }
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 8 })
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  selfTestButton() {
    Button('运行自检调用', { type: ButtonType.Normal })
      .stateEffect(false)
      .fontSize(11.5)
      .fontWeight(FontWeight.Medium)
      .constraintSize({ minHeight: 36 })
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .width('100%')
      .borderRadius(R_CTRL)
      .backgroundColor(this.ui.cardHighBg)
      .fontColor(this.ui.primaryTextFg)
      .accessibilityText('运行网关隔离自检，当前结果：' + this.ui.test)
      .onClick(() => { this.selfTest(); })
  }

  @Builder
  portDialogButton(submit: boolean) {
    Button(submit ? (this.activationSaving ? '保存中…' : (this.ui.connected ? '保存' : '启用')) : '取消',
      { type: ButtonType.Normal })
      .stateEffect(false)
      .width('100%')
      .height(36)
      .fontSize(12)
      .fontWeight(550)
      .fontColor(submit ? '#FFFFFF' : this.ui.subFg)
      .backgroundColor(submit ? this.ui.primaryBg : this.ui.cardHighBg)
      .borderRadius(R_CTRL)
      .enabled(!this.activationSaving)
      .onClick(() => {
        if (submit) {
          this.submitPort();
        } else if (!this.activationSaving) {
          this.closePortDialog();
        }
      })
  }

  @Builder
  connectedHero() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Image($r('app.media.ic_check_circle_outline'))
        .width(74)
        .height(74)
        .fillColor(MX_OK)
        .opacity(0.84)
        .offset({ x: 18, y: 20 })

      Column({ space: 6 }) {
        Column({ space: 2 }) {
          Text(this.ui.headline)
            .fontSize(17)
            .fontWeight(600)
            .fontColor(this.ui.heroFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.ui.subtitle)
            .fontSize(10)
            .fontColor(this.ui.heroSub)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 6 }) {
          Text(this.ui.heroTag)
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.heroModeFg)
          Text(this.ui.heroSubTag)
            .fontSize(9.5)
            .fontWeight(750)
            .fontColor(this.ui.heroTagFg)
            .backgroundColor(this.ui.heroTagBg)
            .borderRadius(R_TAG)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
        }
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ minHeight: 76 })
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 13, right: 13, top: 11, bottom: 11 })
    }
    .width('100%')
    .borderRadius(R_HERO)
    .clip(true)
    .backgroundColor(this.ui.heroBg)
    .accessibilityText(this.ui.headline + '，' + this.ui.subtitle + '，' + this.ui.heroSubTag)
  }

  @Builder
  overviewConnectionCard() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Image($r('app.media.ic_terminal'))
          .width(17)
          .height(17)
          .fillColor(this.ui.connected ? this.ui.okFg : this.ui.textFg)
        Column({ space: 1 }) {
          Text('执行身份')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.identity)
            .fontSize(10)
            .fontColor(this.ui.identityColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_port'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('hdcd 端口')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.port)
            .fontSize(10)
            .fontColor(this.ui.portColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_lan'))
          .width(17)
          .height(17)
          .fillColor(this.ui.gatewayColor)
        Column({ space: 1 }) {
          Text('本地网关')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.gateway)
            .fontSize(10)
            .fontColor(this.ui.gatewayColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  overviewAuthorizationCard() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Image($r('app.media.ic_shield'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('未撤销授权')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text('总计 ' + this.ui.authCount + ' 个未撤销')
            .fontSize(10)
            .fontColor(this.ui.subFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_info'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('管理器版本')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.version)
            .fontSize(10)
            .fontColor(this.ui.subFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  overviewBody() {
    Column({ space: CARD_GAP }) {
      // HomeMiuix StatusCard: active dark-green card with bottom-end clipped CheckCircleOutline
      // watermark, or a BasicComponent-style row with the WarningCard palette when needed.
      if (this.ui.heroKind === 'ok') {
        PressTiltBox({
          content: () => { this.connectedHero() },
          fillWidth: true,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_HERO
        })
        .width('100%')
      } else {
        PressTiltBox({
          content: () => { this.inactiveHero() },
          tiltEnabled: !this.ui.busy && !this.activationSaving,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_HERO
        })
        .width('100%')
        .accessibilityText(this.ui.headline + '，' + this.ui.subtitle)
        .accessibilityDescription(this.ui.busy || this.activationSaving ? '' : '打开 HDC 端口设置')
        .onClick(() => {
          this.openPortDialog();
        })
      }

      // HomeMiuix InfoCard Group 1: uniform Card with icon + title + summary rows
      PressTiltBox({
        content: () => { this.overviewConnectionCard() },
        fillWidth: true,
        pressOverlayColor: this.pressOverlay(),
        borderRadiusValue: R_CARD
      })
      .width('100%')

      // HomeMiuix InfoCard Group 2: total granted registry count + installed metadata version
      PressTiltBox({
        content: () => { this.overviewAuthorizationCard() },
        fillWidth: true,
        pressOverlayColor: this.pressOverlay(),
        borderRadiusValue: R_CARD
      })
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  grantBody() {
    Column({ space: CARD_GAP }) {
      // MIUIX SwitchPreference Card for write capabilities
      PressTiltBox({
        trackSwitchTouch: true,
        switchContent: (onTouch: (event: TouchEvent) => void) => { this.writeSwitchRow(onTouch) },
        pressOverlayColor: this.pressOverlay(),
        borderRadiusValue: R_CARD
      })
      .width('100%')

      // SuperUserMiuix app list header with listed-granted / listed-total fraction
      Row() {
        Text('已读取应用')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ui.subFg)
          .textAlign(TextAlign.Start)
          .layoutWeight(1)
        Text(this.ui.listedAuthCount + ' / ' + this.ui.bundleCount)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.ui.textFg)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(R_TAG)
          .backgroundColor(this.ui.cardHighBg)
      }
      .width('100%')
      .padding({ left: 6, right: 4 })

      if (this.appRows.length === 0) {
        Column({ space: 5 }) {
          Image($r('app.media.ic_shield'))
            .width(20)
            .height(20)
            .fillColor(this.ui.dimFg)
          Text(this.ui.connected ? '未读到应用列表' : '请先在概览页启用服务')
            .fontSize(11)
            .fontColor(this.ui.subFg)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 14, bottom: 14 })
        .borderRadius(R_CARD)
        .backgroundColor(this.ui.cardBg)
      } else {
        // SuperUserMiuix uniform rounded Card per app row with StatusTagMiuix + Switch
        Column({ space: 8 }) {
          Repeat(this.appRows).each((row: RepeatItem<AppRow>) => {
            PressTiltBox({
              trackSwitchTouch: true,
              switchContent: (onTouch: (event: TouchEvent) => void) => { this.appAuthorizationRow(row, onTouch) },
              pressOverlayColor: this.pressOverlay(),
              borderRadiusValue: R_CARD
            })
            .width('100%')
          }).key((row: AppRow) => row.bundle)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  auditEmptyCard() {
    Column({ space: 5 }) {
      Image($r('app.media.ic_audit'))
        .width(20)
        .height(20)
        .fillColor(this.ui.dimFg)
      Text('暂无调用记录')
        .fontSize(11)
        .fontColor(this.ui.subFg)
      Text('授权应用访问网关后显示')
        .fontSize(10.5)
        .fontColor(this.ui.dimFg)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 14, bottom: 14 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  auditLogCard(l: LogRow) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Circle({ width: 6, height: 6 }).fill(l.ok ? this.ui.okSwitchBg : this.ui.errFg)
        Text(l.title)
          .fontSize(11.5)
          .fontWeight(550)
          .fontColor(this.ui.textFg)
          .textAlign(TextAlign.Start)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(l.time)
          .fontSize(10.5)
          .fontColor(this.ui.dimFg)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 6 }) {
        Text(l.ok ? '成功' : '失败')
          .fontSize(9.5)
          .fontWeight(750)
          .fontColor(l.ok ? this.ui.okTagFg : this.ui.errTagFg)
          .backgroundColor(l.ok ? this.ui.okTagBg : this.ui.errTagBg)
          .borderRadius(R_TAG)
          .padding({ left: 5, right: 5, top: 1.5, bottom: 1.5 })
          .flexShrink(0)
        Text(auditNoteLabel(l.note))
          .fontSize(10.5)
          .fontColor(this.ui.subFg)
          .textAlign(TextAlign.Start)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 11, right: 11, top: 9, bottom: 9 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
    .accessibilityText(l.title + '，' + (l.ok ? '成功' : '失败') + '，' + auditNoteLabel(l.note) + '，' + l.time)
  }

  @Builder
  auditBody() {
    Column({ space: CARD_GAP }) {
      Row() {
        Text('调用日志')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.ui.subFg)
          .textAlign(TextAlign.Start)
          .layoutWeight(1)
        PressTiltBox({
          content: () => { this.auditRefreshPill() },
          fillWidth: false,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_TAG
        })
        .accessibilityText('刷新调用日志，最近 ' + this.logRows.length.toString() + ' 条')
        .onClick(() => { this.refreshAudit(); })
      }
      .width('100%')
      .padding({ left: 6, right: 4 })

      if (this.logRows.length === 0) {
        PressTiltBox({
          content: () => { this.auditEmptyCard() },
          fillWidth: true,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_CARD
        })
        .width('100%')
      } else {
        // SulogMiuix uniform rounded Card per log entry
        Column({ space: 8 }) {
          ForEach(this.logRows, (l: LogRow) => {
            PressTiltBox({
              content: () => { this.auditLogCard(l) },
              fillWidth: true,
              pressOverlayColor: this.pressOverlay(),
              borderRadiusValue: R_CARD
            })
            .width('100%')
          }, (l: LogRow) => l.key)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  aboutCard() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Image($r('app.media.ic_info'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('版本')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.version)
            .fontSize(10)
            .fontColor(this.ui.subFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_audit'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('开放能力')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(CAPS.length.toString() + ' 项受控能力')
            .fontSize(10)
            .fontColor(this.ui.subFg)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_shield'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('未撤销授权')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.authCount + ' 个未撤销')
            .fontSize(10)
            .fontColor(this.ui.subFg)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_terminal'))
          .width(17)
          .height(17)
          .fillColor(this.ui.textFg)
        Column({ space: 1 }) {
          Text('连接状态')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.diagLabel)
            .fontSize(10)
            .fontColor(this.ui.subFg)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Row({ space: 10 }) {
        Image($r('app.media.ic_lan'))
          .width(17)
          .height(17)
          .fillColor(this.ui.bgColor)
        Column({ space: 1 }) {
          Text('后台保活')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
          Text(this.ui.bgLabel)
            .fontSize(10)
            .fontColor(this.ui.bgColor)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .borderRadius(R_CARD)
    .backgroundColor(this.ui.cardBg)
  }

  @Builder
  settingsBody() {
    Column({ space: 8 }) {
      // SettingsMiuix Card 0: Appearance theme selector (explicit Black / White segmented choice)
      Column({ space: 5 }) {
        Row({ space: 8 }) {
          Image($r('app.media.ic_theme'))
            .width(16)
            .height(16)
            .fillColor(this.ui.textFg)
          Text('外观主题')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.ui.textFg)
            .textAlign(TextAlign.Start)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')

        Row({ space: 4 }) {
          PressTiltBox({
            content: () => { this.themeButton(false) },
            pressOverlayColor: this.pressOverlay(),
            borderRadiusValue: 9
          })
          .height(32)
          .layoutWeight(1)

          PressTiltBox({
            content: () => { this.themeButton(true) },
            pressOverlayColor: this.pressOverlay(),
            borderRadiusValue: 9
          })
          .height(32)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(3)
        .borderRadius(R_CTRL)
        .backgroundColor(this.ui.cardHighBg)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(R_CARD)
      .backgroundColor(this.ui.cardBg)

      // SettingsMiuix connection preferences share the activation dialog with Overview.
      Column() {
        PressTiltBox({
          content: () => { this.settingsPortRow() },
          tiltEnabled: !this.ui.busy && !this.activationSaving,
          pressOverlayColor: this.pressOverlay()
        })
        .width('100%')
        .accessibilityText('设置 HDC 端口，' + (this.ui.manual > 0 ? this.ui.manual.toString() : '未设置'))
        .onClick(() => { this.openPortDialog(); })

        if (this.ui.autoEnabled) {
          Row() {
            Divider().color(this.ui.cardHighBg)
          }
          .width('100%')
          .padding({ left: 37, right: 12 })
          .backgroundColor(this.ui.cardBg)

          PressTiltBox({
            content: () => { this.settingsDisableRow() },
            tiltEnabled: !this.activationSaving,
            pressOverlayColor: this.pressOverlay()
          })
          .width('100%')
          .accessibilityText('停用自动启用，关闭服务与自动重连')
          .onClick(() => { this.disableAutoEnable(); })
        }
      }
      .width('100%')
      .borderRadius(R_CARD)
      .clip(true)

      // SettingsMiuix Card 2: Gateway self-test
      Column({ space: 9 }) {
        Row({ space: 10 }) {
          Image($r('app.media.ic_shield'))
            .width(17)
            .height(17)
            .fillColor(this.ui.testColor)
          Column({ space: 1 }) {
            Text('网关隔离自检')
              .fontSize(11.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.ui.textFg)
            Text(this.ui.test)
              .fontSize(10.5)
              .fontColor(this.ui.testColor)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')

        PressTiltBox({
          content: () => { this.selfTestButton() },
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_CTRL
        })
        .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 11, bottom: 11 })
      .borderRadius(R_CARD)
      .backgroundColor(this.ui.cardBg)

      PressTiltBox({
        content: () => { this.aboutCard() },
        fillWidth: true,
        pressOverlayColor: this.pressOverlay(),
        borderRadiusValue: R_CARD
      })
      .width('100%')

      Text('无 Root · 不改系统分区 · 不绕过签名')
        .fontSize(10.5)
        .fontColor(this.ui.dimFg)
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 2 })
    }
    .width('100%')
  }

  @Builder
  portDialog() {
    Column({ space: 10 }) {
      Column({ space: 3 }) {
        Text(this.ui.connected ? '更新 HDC 端口' : '启用服务')
          .fontSize(18)
          .fontWeight(600)
          .fontColor(this.ui.textFg)
          .textAlign(TextAlign.Center)
          .id(PORT_DIALOG_FOCUS_ID)
          .focusable(true)
          .onAppear(() => { this.focusForeground(); })
        Text('输入本机无线调试端口')
          .fontSize(11)
          .fontColor(this.ui.subFg)
          .textAlign(TextAlign.Center)
      }
      .width('100%')

      Column({ space: 4 }) {
        TextInput({ text: this.portText, placeholder: 'HDC 端口号 (1024-65535)' })
          .type(InputType.Number)
          .cancelButton({ style: CancelButtonStyle.INVISIBLE })
          .enterKeyType(EnterKeyType.Done)
          .height(36)
          .width('100%')
          .fontSize(13)
          .placeholderFont({ size: 11 })
          .padding({ left: 8, right: 6 })
          .backgroundColor(this.ui.cardHighBg)
          .fontColor(this.ui.textFg)
          .placeholderColor(this.ui.dimFg)
          .caretColor(this.ui.primaryTextFg)
          .borderRadius(R_CTRL)
          .accessibilityText('HDC 端口号，1024 到 65535')
          .onFocus(() => {
            this.portInputFocused = true;
            this.crownFocus.cancel();
          })
          .onBlur(() => { this.portInputFocused = false; })
          .onChange((value: string) => {
            this.portText = value;
            this.activationError = '';
          })
          .onSubmit(() => { this.submitPort(); })
        if (this.activationError.length > 0) {
          Text(this.activationError)
            .fontSize(10.5)
            .fontColor(this.ui.errFg)
            .width('100%')
            .padding({ left: 4, right: 4 })
        }
      }
      .width('100%')

      Row({ space: 7 }) {
        PressTiltBox({
          content: () => { this.portDialogButton(false) },
          tiltEnabled: !this.activationSaving,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_CTRL
        })
        .height(36)
        .layoutWeight(1)

        PressTiltBox({
          content: () => { this.portDialogButton(true) },
          tiltEnabled: !this.activationSaving,
          pressOverlayColor: this.pressOverlay(),
          borderRadiusValue: R_CTRL
        })
        .height(36)
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('78%')
    .padding({ left: 13, right: 13, top: 14, bottom: 13 })
    .borderRadius(R_HERO)
    .backgroundColor(this.ui.cardBg)
    .onDigitalCrown((event: CrownEvent) => { event.stopPropagation(); })
  }

  // ---------------------------------------------------------------- slide

  @Builder
  slide(index: number, title: string, scroller: Scroller) {
    Column() {
      Text(title)
        .fontSize(14)
        .fontColor(this.ui.textFg)
        .fontWeight(FontWeight.Bold)
        .letterSpacing(index === 0 ? 1.2 : 0.4)
        .constraintSize({ minHeight: 22 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 12, bottom: 4 })

      Scroll(scroller) {
        Column() {
          if (index === 0) { this.overviewBody() }
          else if (index === 1) { this.grantBody() }
          else if (index === 2) { this.auditBody() }
          else { this.settingsBody() }
        }
        .width('100%')
        .padding({ top: 4, bottom: this.slideBottomPadding })
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
          setCrownScrollHeight(scroller, Number(size.height), false);
        })
      }
      .width(`${SLIDE_WIDTH * 100}%`)
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .margin({ bottom: SLIDE_BOTTOM_MARGIN })
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(SLIDE_FADE_LENGTH) })
      .friction(0.6)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => {
        setCrownScrollHeight(scroller, Number(size.height), true);
      })
      .id('oz-slide-' + index)
      .focusable(this.tab === index && !this.portDialogOpen)
      .focusOnTouch(true)
      .defaultFocus(index === 0)
      .onAppear(() => {
        if (this.tab === index && !this.portDialogOpen) { this.focusForeground(); }
      })
      .onDigitalCrown((event: CrownEvent) => { this.scrollWithCrown(event, index); })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      ArcSwiper(this.pager) {
        this.slide(0, 'OHAZUKU', this.s0)
        this.slide(1, 'SHELL 用户', this.s1)
        this.slide(2, '日志', this.s2)
        this.slide(3, '设置', this.s3)
      }
      .width('100%')
      .height('100%')
      .index(this.tab)
      .vertical(false)
      .focusable(!this.portDialogOpen)
      .accessibilityLevel(this.portDialogOpen ? 'no-hide-descendants' : 'auto')
      .indicator(new ArcDotIndicator()
        .arcDirection(ArcDirection.SIX_CLOCK_DIRECTION)
        .itemColor(this.ui.dotIdle)
        .selectedItemColor(this.ui.primaryBg)
        .backgroundColor('#00000000')
        .maskColor(new LinearGradient([{ color: '#00000000', offset: 0 }, { color: '#00000000', offset: 1 }])))
      .onDigitalCrown((event: CrownEvent) => { this.scrollWithCrown(event, this.tab); })
      .onChange((index: number) => {
        this.tab = index;
        if (!this.portDialogOpen) { this.focusForeground(); }
      })
      .onAnimationEnd(() => {
        if (!this.portDialogOpen) { this.focusForeground(); }
      })

      if (this.portDialogOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.ui.lightTheme ? '#77000000' : '#66000000')
          .accessibilityLevel('no')
          .onClick(() => {
            if (!this.activationSaving) { this.closePortDialog(); }
          })
        this.portDialog()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.ui.canvasBg)
    .focusable(true)
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.resizeSlidePadding(Number(size.width)); })
  }
}
