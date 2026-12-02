// Focus is optional: a hidden or animating ArcSwiper child must never kill the app.
export class CrownFocus {
  private timer: number = -1;
  private epoch: number = 0;

  request(action: () => void, active: () => boolean): void {
    this.cancel();
    this.defer(action, active, this.epoch, 0);
  }

  cancel(): void {
    this.epoch++;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private defer(action: () => void, active: () => boolean, ticket: number, attempt: number): void {
    this.timer = setTimeout(() => {
      if (ticket !== this.epoch) { return; }
      this.timer = -1;
      try {
        if (!active()) { return; }
        action();
      } catch (err) {
        if (ticket === this.epoch && attempt < 5) {
          this.defer(action, active, ticket, attempt + 1);
        }
      }
    }, 80);
  }
}
