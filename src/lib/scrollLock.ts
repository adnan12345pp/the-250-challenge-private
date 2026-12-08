// Keeps the page behind a dialog still. `overflow: hidden` is not enough on iPhones, so the body is pinned where it
// is and put back afterwards.

interface ScrollView {
  scrollY: number;
  scrollTo: (x: number, y: number) => void;
}

interface BodyStyle {
  position: string;
  top: string;
  left: string;
  right: string;
  width: string;
}

// Returns the release; calling it a second time does nothing.
export function lockScroll(view: ScrollView, doc: { body: { style: BodyStyle } }): () => void {
  const y = view.scrollY;
  const style = doc.body.style;
  const before: BodyStyle = { position: style.position, top: style.top, left: style.left, right: style.right, width: style.width };
  Object.assign(style, { position: 'fixed', top: `-${y}px`, left: '0', right: '0', width: '100%' });
  let locked = true;
  return () => {
    if (!locked) return;
    locked = false;
    Object.assign(style, before);
    view.scrollTo(0, y);
  };
}
