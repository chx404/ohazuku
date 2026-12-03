// Focus is optional: a hidden or animating ArcSwiper child must never kill the app.
export class CrownFocus {
  private timer: number = -1;
  private epoch: number = 0;

  request(action: () => void, active: () => boolean): void {
    this.cancel();
    this.tryFocus(action, active, this.epoch, 0);
  }

  cancel(): void {
    this.epoch++;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private tryFocus(action: () => void, active: () => boolean, ticket: number, attempt: number): void {
    if (ticket !== this.epoch || !active()) { return; }
    try {
      action();
    } catch (err) {
      if (ticket !== this.epoch || attempt === 3) { return; }
      this.timer = setTimeout(() => {
        if (ticket !== this.epoch) { return; }
        this.timer = -1;
        this.tryFocus(action, active, ticket, attempt + 1);
      }, attempt === 0 ? 0 : 16);
    }
  }
}
