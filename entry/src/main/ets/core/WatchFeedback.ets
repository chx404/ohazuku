class CrownScrollState {
  target: number = 0;
  lastTick: number = 0;
  direction: number = 0;
  viewportHeight: number = -1;
  contentHeight: number = -1;
}

const crownStates: WeakMap<Scroller, CrownScrollState> = new WeakMap<Scroller, CrownScrollState>();

function crownState(scroller: Scroller): CrownScrollState {
  let state: CrownScrollState | undefined = crownStates.get(scroller);
  if (state === undefined) {
    state = new CrownScrollState();
    crownStates.set(scroller, state);
  }
  return state;
}

export function setCrownScrollHeight(scroller: Scroller, height: number, viewport: boolean): void {
  if (!Number.isFinite(height) || height < 0) { return; }
  const state: CrownScrollState = crownState(scroller);
  if (viewport) {
    state.viewportHeight = height;
  } else {
    state.contentHeight = height;
  }
}

/** Accumulate new crown ticks against the latest animation target. */
export function crownScroll(event: CrownEvent, scroller: Scroller): void {
  event.stopPropagation();
  const state: CrownScrollState = crownState(scroller);
  if (event.action === CrownAction.END) {
    state.lastTick = 0;
    return;
  }

  try {
    const current: number = Math.max(0, scroller.currentOffset().yOffset);
    const now: number = Date.now();
    const degree: number = Number.isFinite(event.degree) ? -event.degree : 0;
    const direction: number = Math.sign(degree);
    if (event.action === CrownAction.BEGIN || now - state.lastTick > 160
      || (direction !== 0 && direction !== state.direction)) {
      state.target = current;
    }
    state.lastTick = now;
    if (direction === 0) { return; }
    state.direction = direction;
    if (direction > 0 && scroller.isAtEnd()) {
      state.target = current;
      return;
    }

    const velocity: number = Number.isFinite(event.angularVelocity) ? Math.abs(event.angularVelocity) : 0;
    const gain: number = 2.5 + 2.5 * (velocity / (velocity + 160));
    const maxOffset: number = state.viewportHeight >= 0 && state.contentHeight >= 0
      ? Math.max(0, state.contentHeight - state.viewportHeight) : Number.POSITIVE_INFINITY;
    state.target = Math.max(0, Math.min(maxOffset, state.target + degree * gain));
    if (state.target === current) { return; }
    try {
      scroller.scrollTo({ xOffset: 0, yOffset: state.target, animation: { duration: 95, curve: Curve.EaseOut } });
    } catch (err) {
      scroller.scrollBy(0, state.target - current);
    }
  } catch (err) {
    // The view can be briefly detached during a page transition.
  }
}
