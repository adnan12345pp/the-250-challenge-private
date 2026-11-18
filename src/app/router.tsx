import { createBrowserRouter } from 'react-router';
import { Placeholder } from '../components/ui/Placeholder';
import { ChangePasswordPage } from '../features/auth/ChangePasswordPage';
import { DashboardPlaceholder } from '../features/auth/DashboardPlaceholder';
import { ForgotPasswordPage } from '../features/auth/ForgotPasswordPage';
import { RedirectIfSignedIn, RequireAdmin, RequireAuth } from '../features/auth/guards';
import { LoginPage } from '../features/auth/LoginPage';
import { LogoutButton } from '../features/auth/LogoutButton';
import { SignupPage } from '../features/auth/SignupPage';
import { GuestDashboard } from '../features/guest/GuestDashboard';
import { Splash } from '../features/splash/Splash';

// "/" is the splash, which hands off to "/home" (guest dashboard).
// /dashboard, /settings and /admin are guarded placeholders (content comes in later stages).
export const router = createBrowserRouter([
  { path: '/', element: <Splash /> },
  { path: '/home', element: <GuestDashboard /> },
  {
    path: '/login',
    element: (
      <RedirectIfSignedIn>
        <LoginPage />
      </RedirectIfSignedIn>
    ),
  },
  {
    path: '/signup',
    element: (
      <RedirectIfSignedIn>
        <SignupPage />
      </RedirectIfSignedIn>
    ),
  },
  {
    path: '/forgot-password',
    element: (
      <RedirectIfSignedIn>
        <ForgotPasswordPage />
      </RedirectIfSignedIn>
    ),
  },
  {
    path: '/change-password',
    element: (
      <RequireAuth allowMustChange>
        <ChangePasswordPage />
      </RequireAuth>
    ),
  },
  {
    path: '/dashboard',
    element: (
      <RequireAuth>
        <DashboardPlaceholder />
      </RequireAuth>
    ),
  },
  {
    path: '/settings',
    element: (
      <RequireAuth>
        <Placeholder name="Settings" path="/settings">
          <LogoutButton />
        </Placeholder>
      </RequireAuth>
    ),
  },
  {
    path: '/admin',
    element: (
      <RequireAdmin>
        <Placeholder name="Admin" path="/admin">
          <LogoutButton />
        </Placeholder>
      </RequireAdmin>
    ),
  },
]);
