import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import { mustChangePassword } from '../auth/mustChange';
import { useAuth } from '../auth/useAuth';
import { SPLASH_MAX_WAIT_MS, SPLASH_MS, splashDestination } from './destination';
import './splash.css';

// "/" only: stays on screen until it is known where this visitor belongs, then goes there once (see destination.ts).
export function Splash() {
  const navigate = useNavigate();
  const auth = useAuth();
  // Reduced motion: no shortest time on screen.
  const [minimumDone, setMinimumDone] = useState(() => window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  const [timedOut, setTimedOut] = useState(false);

  // set once, so a change in the login does not start the waiting again
  useEffect(() => {
    const minimum = window.setTimeout(() => setMinimumDone(true), SPLASH_MS);
    const cap = window.setTimeout(() => setTimedOut(true), SPLASH_MAX_WAIT_MS);
    return () => {
      window.clearTimeout(minimum);
      window.clearTimeout(cap);
    };
  }, []);

  const to = splashDestination({
    status: auth.status,
    isAdmin: auth.isAdmin,
    mustChange: mustChangePassword(auth.user),
    online: navigator.onLine,
    minimumDone,
    timedOut,
  });

  useEffect(() => {
    if (to) void navigate(to, { replace: true });
  }, [to, navigate]);

  return (
    <main className="splash">
      <div className="splash__tile">
        <img className="splash__logo" src={logo} alt={copy.brand.logoAlt} />
      </div>
      <h1 className="splash__name">{copy.brand.trustName}</h1>
      <p className="splash__tagline">{copy.brand.tagline}</p>
      <div className="splash__bar" aria-hidden="true">
        <div className="splash__bar-fill" />
      </div>
      <span className="visually-hidden" role="status">
        {copy.splash.status}
      </span>
    </main>
  );
}
