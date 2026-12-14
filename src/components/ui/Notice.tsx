import type { ReactNode } from 'react';
import './ui.css';

interface NoticeProps {
  tone?: 'info' | 'error';
  title?: string;
  className?: string;
  children: ReactNode;
}

export function Notice({ tone = 'info', title, className, children }: NoticeProps) {
  const classes = ['notice', `notice--${tone}`, className].filter(Boolean).join(' ');
  return (
    <div className={classes} role={tone === 'error' ? 'alert' : 'status'}>
      {title && <p className="notice__title">{title}</p>}
      <div className="notice__body">{children}</div>
    </div>
  );
}
