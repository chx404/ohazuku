import { curves } from '@kit.ArkUI';

@Builder
function defaultEmptyBuilder() {}

type SwitchTouch = (event: TouchEvent) => void;

@Builder
function defaultSwitchBuilder(_onTouch: SwitchTouch) {}

export class PressTiltPose {
  axisX: number = 1;
  axisY: number = 0;
  angle: number = 0;
  scale: number = 0.97;
}

function pressPose(x: number, y: number, width: number, height: number): PressTiltPose {
  const pose: PressTiltPose = new PressTiltPose();
  if (width <= 0 || height <= 0 || !Number.isFinite(x) || !Number.isFinite(y)) { return pose; }
  const nx: number = Math.max(-1, Math.min(1, 2 * x / width - 1));
  const ny: number = Math.max(-1, Math.min(1, 2 * y / height - 1));
  const radius: number = Math.hypot(nx, ny);
  if (radius <= 0.06) { return pose; }
  const strength: number = Math.max(0, Math.min(1, (radius - 0.06) / 0.94));
  pose.axisX = -ny / radius;
  pose.axisY = nx / radius;
  pose.angle = (width >= 120 ? 5 : 7) * strength;
  pose.scale += 0.01 * strength;
  return pose;
}

/** Tracks a single press against the stationary bounds shared by buttons and switch rows. */
export class PressTiltTouch {
  private width: number = 0;
  private height: number = 0;
  private globalX: number = 0;
  private globalY: number = 0;
  private pressWidth: number = 0;
  private pressHeight: number = 0;
  private pointerId: number = -1;
  private downLocalX: number = 0;
  private downLocalY: number = 0;
  private downWindowX: number = 0;
  private downWindowY: number = 0;

  measure(area: Area): void {
    const width: number = Number(area.width);
    const height: number = Number(area.height);
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) { return; }
    this.width = width;
    this.height = height;
    this.globalX = Number(area.globalPosition.x);
    this.globalY = Number(area.globalPosition.y);
  }

  reset(): void {
    this.pointerId = -1;
  }

  update(event: TouchEvent, fromSwitch: boolean): PressTiltPose | null {
    if (event.touches.length !== 1) {
      this.reset();
      return null;
    }
    const touch: TouchObject = event.touches[0];
    if (event.type === TouchType.Down) {
      if (this.width === 0 && !fromSwitch) { this.measure(event.target.area); }
      this.pointerId = touch.id;
      this.pressWidth = this.width;
      this.pressHeight = this.height;
      this.downWindowX = touch.windowX;
      this.downWindowY = touch.windowY;
      // A Toggle reports local coordinates relative to its own track.
      if (fromSwitch) {
        const globalX: number = this.width > 0 ? this.globalX : Number(event.target.area.globalPosition.x);
        const globalY: number = this.height > 0 ? this.globalY : Number(event.target.area.globalPosition.y);
        this.downLocalX = touch.windowX - globalX;
        this.downLocalY = touch.windowY - globalY;
      } else {
        this.downLocalX = touch.x;
        this.downLocalY = touch.y;
      }
      return pressPose(this.downLocalX, this.downLocalY, this.pressWidth, this.pressHeight);
    }

    if (event.type !== TouchType.Move || this.pointerId < 0 || touch.id !== this.pointerId) {
      this.reset();
      return null;
    }
    const dx: number = touch.windowX - this.downWindowX;
    const dy: number = touch.windowY - this.downWindowY;
    if (dx * dx + dy * dy > 121) {
      this.reset();
      return null;
    }
    return pressPose(this.downLocalX + dx, this.downLocalY + dy, this.pressWidth, this.pressHeight);
  }
}

@Component
export struct PressTiltBox {
  @BuilderParam content: () => void = defaultEmptyBuilder;
  @BuilderParam switchContent: (onTouch: SwitchTouch) => void = defaultSwitchBuilder;
  @Prop trackSwitchTouch: boolean = false;
  @Prop @Watch('tiltEnabledChanged') tiltEnabled: boolean = true;
  @Prop fillWidth: boolean = true;
  @Prop pressOverlayColor: string = '';
  @Prop borderRadiusValue: number = 0;
  @State private tiltAxisX: number = 1;
  @State private tiltAxisY: number = 0;
  @State private tiltAngle: number = 0;
  @State private pressScale: number = 1;
  @State private overlayOpacity: number = 0;
  private touch: PressTiltTouch = new PressTiltTouch();
  private switchTouch: SwitchTouch = (event: TouchEvent): void => this.trackTouch(event, true);

  private tiltEnabledChanged(): void {
    if (!this.tiltEnabled) { this.release(); }
  }

  aboutToDisappear(): void {
    this.release();
  }

  private release(): void {
    this.touch.reset();
    if (this.tiltAngle === 0 && this.pressScale === 1 && this.overlayOpacity === 0) { return; }
    const context = this.getUIContext();
    context.animateTo({ duration: 150, curve: Curve.Friction }, () => {
      this.tiltAngle = 0;
    });
    context.animateTo({ curve: curves.springMotion(0.28, 0.78) }, () => {
      this.pressScale = 1;
      this.overlayOpacity = 0;
    });
  }

  private trackTouch(event: TouchEvent, fromSwitch: boolean): void {
    if (!this.tiltEnabled) { return; }
    const pose: PressTiltPose | null = this.touch.update(event, fromSwitch);
    if (pose === null) {
      this.release();
      return;
    }
    this.getUIContext().animateTo({
      duration: event.type === TouchType.Down ? 75 : 35,
      curve: Curve.EaseOut
    }, () => {
      this.tiltAxisX = pose.axisX;
      this.tiltAxisY = pose.axisY;
      this.tiltAngle = pose.angle;
      this.pressScale = pose.scale;
      this.overlayOpacity = 1;
    });
  }

  @Builder
  pressOverlay() {
    Stack()
      .borderRadius(this.borderRadiusValue)
      .clip(true)
      .backgroundColor(this.pressOverlayColor)
      .opacity(this.overlayOpacity)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  build() {
    Stack() {
      Stack() {
        if (this.trackSwitchTouch) {
          this.switchContent(this.switchTouch)
        } else {
          this.content()
        }
      }
      .width(this.fillWidth ? '100%' : LayoutPolicy.wrapContent)
      .overlay(this.pressOverlay())
      .rotate({
        x: this.tiltAxisX, y: this.tiltAxisY, z: 0, angle: this.tiltAngle,
        centerX: '50%', centerY: '50%', perspective: 0
      })
      .scale({ x: this.pressScale, y: this.pressScale, centerX: '50%', centerY: '50%' })
    }
    .width(this.fillWidth ? '100%' : LayoutPolicy.wrapContent)
    .onAreaChange((_previous: Area, area: Area) => { this.touch.measure(area); })
    .onTouch((event: TouchEvent) => {
      if (!this.trackSwitchTouch) { this.trackTouch(event, false); }
    })
  }
}
