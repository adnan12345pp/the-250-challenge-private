import type { ReactNode } from 'react';
import './ui.css';

interface CardProps {
  children: ReactNode;
  className?: string;
  id?: string;
  'aria-labelledby'?: string;
}

export function Card({ children, className, id, 'aria-labelledby': labelledBy }: CardProps) {
  return (
    <section id={id} className={className ? `card ${className}` : 'card'} aria-labelledby={labelledBy}>
      {children}
    </section>
  );
}
