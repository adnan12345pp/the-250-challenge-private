import { createBrowserRouter } from 'react-router';
import { Placeholder } from '../components/ui/Placeholder';
import { ChangePasswordPage } from '../features/auth/ChangePasswordPage';
import { ForgotPasswordPage } from '../features/auth/ForgotPasswordPage';
import { RedirectIfSignedIn, RequireAdmin, RequireAuth } from '../features/auth/guards';
import { LoginPage } from '../features/auth/LoginPage';
import { LogoutButton } from '../features/auth/LogoutButton';
import { SignupPage } from '../features/auth/SignupPage';
import { Dashboard } from '../features/dashboard/Dashboard';
import { GuestDashboard } from '../features/guest/GuestDashboard';
import { AddMember } from '../features/settings/AddMember';
import { EditProfile } from '../features/settings/EditProfile';
import { Settings } from '../features/settings/Settings';
import { Splash } from '../features/splash/Splash';

// "/" is the splash, which hands off to "/home" (guest dashboard).
// /dashboard and /settings are the signed-in user screens; /admin is a guarded placeholder (later stage).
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
        <Dashboard />
      </RequireAuth>
    ),
  },
  {
    path: '/settings',
    element: (
      <RequireAuth>
        <Settings />
      </RequireAuth>
    ),
  },
  {
    path: '/settings/profile',
    element: (
      <RequireAuth>
        <EditProfile />
      </RequireAuth>
    ),
  },
  {
    path: '/settings/add-member',
    element: (
      <RequireAuth>
        <AddMember />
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
