import { useEffect } from 'react';
import { useNavigate } from 'react-router';
import logo from '../../assets/logo.webp';
import { copy } from '../../content/copy';
import './splash.css';

const SPLASH_MS = 1500;

export function Splash() {
  const navigate = useNavigate();

  useEffect(() => {
    // Reduced motion: skip the wait entirely.
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      void navigate('/home', { replace: true });
      return;
    }
    const id = window.setTimeout(() => {
      void navigate('/home', { replace: true });
    }, SPLASH_MS);
    return () => window.clearTimeout(id);
  }, [navigate]);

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
