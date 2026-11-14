import { createBrowserRouter } from 'react-router';
import { Placeholder } from '../components/ui/Placeholder';
import { GuestDashboard } from '../features/guest/GuestDashboard';
import { Splash } from '../features/splash/Splash';

// "/" is the splash, which hands off to "/home" (guest dashboard).
// The other routes are still placeholder screens: each shows its name and path.
export const router = createBrowserRouter([
  { path: '/', element: <Splash /> },
  { path: '/home', element: <GuestDashboard /> },
  { path: '/login', element: <Placeholder name="Login" path="/login" /> },
  { path: '/signup', element: <Placeholder name="Sign up" path="/signup" /> },
  { path: '/dashboard', element: <Placeholder name="Dashboard" path="/dashboard" /> },
  { path: '/settings', element: <Placeholder name="Settings" path="/settings" /> },
  { path: '/admin', element: <Placeholder name="Admin" path="/admin" /> },
]);
