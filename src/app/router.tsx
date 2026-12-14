import { createBrowserRouter, Outlet, type RouteObject } from 'react-router';
import { ScrollToTop } from './ScrollToTop';
import { AdminDashboard } from '../features/admin/AdminDashboard';
import { AdminLayout } from '../features/admin/AdminLayout';
import { HistoryPage } from '../features/admin/HistoryPage';
import { PaymentsPage } from '../features/admin/PaymentsPage';
import { ProfilesPage } from '../features/admin/ProfilesPage';
import { ChangePasswordPage } from '../features/auth/ChangePasswordPage';
import { ForgotPasswordPage } from '../features/auth/ForgotPasswordPage';
import { RedirectIfSignedIn, RequireAdmin, RequireAuth } from '../features/auth/guards';
import { LoginPage } from '../features/auth/LoginPage';
import { SignupPage } from '../features/auth/SignupPage';
import { Dashboard } from '../features/dashboard/Dashboard';
import { GuestDashboard } from '../features/guest/GuestDashboard';
import { AddMember } from '../features/settings/AddMember';
import { EditProfile } from '../features/settings/EditProfile';
import { PaymentHistoryPage } from '../features/settings/PaymentHistoryPage';
import { Settings } from '../features/settings/Settings';
import { AboutPage } from '../features/info/AboutPage';
import { CrashScreen } from '../features/info/CrashScreen';
import { NotFoundPage } from '../features/info/NotFoundPage';
import { InstructionsPage } from '../features/instructions/InstructionsPage';
import { PrivacyPage } from '../features/info/PrivacyPage';
import { Splash } from '../features/splash/Splash';
import { SIGNUP_PATH } from './paths';

// "/" is the splash, which hands off to the visitor's own home: "/home" (guest), "/dashboard", "/admin" or
// "/change-password" (see features/splash/destination.ts).
// /dashboard and /settings are the signed-in user screens; /admin (dashboard, payments) is the admin area, guarded.
// /about, /privacy and /instructions are public reading pages; any unknown URL shows the not-found page.
const routes: RouteObject[] = [
  { path: '/', element: <Splash /> },
  { path: '/home', element: <GuestDashboard /> },
  { path: '/about', element: <AboutPage /> },
  { path: '/privacy', element: <PrivacyPage /> },
  { path: '/instructions', element: <InstructionsPage /> },
  {
    path: '/login',
    element: (
      <RedirectIfSignedIn>
        <LoginPage />
      </RedirectIfSignedIn>
    ),
  },
  {
    path: SIGNUP_PATH,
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
    path: '/settings/history',
    element: (
      <RequireAuth>
        <PaymentHistoryPage />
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
        <AdminLayout />
      </RequireAdmin>
    ),
    children: [
      { index: true, element: <AdminDashboard /> },
      { path: 'payments', element: <PaymentsPage /> },
      { path: 'profiles', element: <ProfilesPage /> },
      { path: 'history', element: <HistoryPage /> },
    ],
  },
  { path: '*', element: <NotFoundPage /> },
];

function RootLayout() {
  return (
    <>
      <ScrollToTop />
      <Outlet />
    </>
  );
}

// One pathless parent carries the error screen and route scroll reset, so every page starts at the top unless a hash
// targets an anchor, and a crash in ANY page shows a friendly screen (no error details) instead of the router's default one.
export const router = createBrowserRouter([{ element: <RootLayout />, errorElement: <CrashScreen />, children: routes }]);
