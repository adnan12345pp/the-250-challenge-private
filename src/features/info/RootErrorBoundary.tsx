import { Component, type ReactNode } from 'react';
import { CrashScreen } from './CrashScreen';

interface State {
  crashed: boolean;
}

// Safety net around the whole app (providers and router). Errors inside a route are caught by the router's own
// errorElement (RouteError); this catches what is left, for example a crash in a provider.
export class RootErrorBoundary extends Component<{ children: ReactNode }, State> {
  state: State = { crashed: false };

  static getDerivedStateFromError(): State {
    return { crashed: true };
  }

  render() {
    return this.state.crashed ? <CrashScreen /> : this.props.children;
  }
}
