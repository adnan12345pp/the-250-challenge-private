import './ui.css';

interface SkeletonProps {
  variant: 'line' | 'figure' | 'control' | 'qr';
}

export function Skeleton({ variant }: SkeletonProps) {
  return <div className={`skeleton skeleton--${variant}`} aria-hidden="true" />;
}
