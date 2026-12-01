// /settings?p=<id>#shares (the "Change shares" link on the dashboard) opens Settings at that member's share card.
export const SHARES_ANCHOR = 'shares';

export function wantsSharesCard(hash: string): boolean {
  return hash === `#${SHARES_ANCHOR}`;
}

// Scrolls the share card into view. Called once the card has been drawn (the page loads its data first), so the
// scroll cannot happen before the element exists. Returns whether the element was found.
export function scrollToShares(doc: Pick<Document, 'getElementById'> = document): boolean {
  const element = doc.getElementById(SHARES_ANCHOR);
  if (!element) return false;
  element.scrollIntoView({ block: 'start' });
  return true;
}
