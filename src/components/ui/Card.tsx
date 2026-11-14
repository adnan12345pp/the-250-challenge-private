import type { ReactNode } from 'react';
import './ui.css';

interface CardProps {
  children: ReactNode;
  className?: string;
  'aria-labelledby'?: string;
}

export function Card({ children, className, 'aria-labelledby': labelledBy }: CardProps) {
  return (
    <section className={className ? `card ${className}` : 'card'} aria-labelledby={labelledBy}>
      {children}
    </section>
  );
}
