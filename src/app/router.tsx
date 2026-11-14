import { createBrowserRouter } from 'react-router';
import { Placeholder } from '../components/ui/Placeholder';

// Placeholder screens only: each route shows its name and path.
export const router = createBrowserRouter([
  { path: '/', element: <Placeholder name="Guest splash" path="/" /> },
  { path: '/login', element: <Placeholder name="Login" path="/login" /> },
  { path: '/signup', element: <Placeholder name="Sign up" path="/signup" /> },
  { path: '/dashboard', element: <Placeholder name="Dashboard" path="/dashboard" /> },
  { path: '/settings', element: <Placeholder name="Settings" path="/settings" /> },
  { path: '/admin', element: <Placeholder name="Admin" path="/admin" /> },
]);
