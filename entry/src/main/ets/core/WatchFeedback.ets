class CrownScrollState {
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

export function crownScroll(event: CrownEvent, scroller: Scroller): void {
  event.stopPropagation();
  if (event.action === CrownAction.END) { return; }
  const degree: number = Number.isFinite(event.degree) ? -event.degree : 0;
  if (degree === 0) { return; }

  const state: CrownScrollState = crownState(scroller);
  const delta: number = degree * 2.5;
  try {
    const current: number = scroller.currentOffset().yOffset;
    if (!Number.isFinite(current)) { return; }
    const maxOffset: number = state.viewportHeight >= 0 && state.contentHeight >= 0
      ? Math.max(0, state.contentHeight - state.viewportHeight) : Number.POSITIVE_INFINITY;
    const boundedCurrent: number = Math.max(0, Math.min(maxOffset, current));
    const target: number = Math.max(0, Math.min(maxOffset, boundedCurrent + delta));
    if (target === current) { return; }
    try {
      scroller.scrollTo({ xOffset: 0, yOffset: target, animation: false, canOverScroll: false });
    } catch (err) {
      scroller.scrollBy(0, target - current);
    }
  } catch (err) {
    // The view can be briefly detached during a page transition.
  }
}
