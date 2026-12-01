import { describe, expect, it } from 'vitest';
import logout from './LogoutButton.tsx?raw';
import info from '../info/InfoPage.tsx?raw';
import notFound from '../info/NotFoundPage.tsx?raw';
import guards from './guards.tsx?raw';

// No DOM test setup in this project: the wiring is guarded by reading the source.
describe('logout and home links', () => {
  it('logout goes to the guest home (page replaced first, then the session ends)', () => {
    expect(logout).toContain("navigate('/home', { replace: true })");
    expect(logout.indexOf("navigate('/home'")).toBeLessThan(logout.indexOf('await signOut()'));
  });
  it('protected routes still send a signed-out visitor to login', () => {
    expect(guards.match(/auth\.status === 'signedOut'\) return <Navigate to="\/login"/g)?.length).toBe(2);
  });
  it('About, Privacy and the 404 page use the home path of the current user, not a fixed /home', () => {
    for (const source of [info, notFound]) {
      expect(source).toContain('useHomePath()');
      expect(source).not.toContain('to="/home"');
    }
  });
});
