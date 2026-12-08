import type { ReactNode } from 'react';
import { ChevronDownIcon } from '../../components/ui/icons';
import { TextWithOfficePhones } from '../../components/ui/TextWithOfficePhones';
import type { GuideContent } from '../../content/instructions';
import './instructions.css';

interface InstructionsContentProps {
  content: GuideContent;
  // the id of the title (the popup is labelled by it)
  titleId: string;
  // the groups A, B, C: closed in the popup, open on the page
  groupsOpen: boolean;
}

// One group of the registered donors' section: a native <details>, so it opens without any script. The closed heading
// says that it can be opened; the chevron turns when it is.
function Group({ heading, hint, open, children }: { heading: string; hint: string; open: boolean; children: ReactNode }) {
  return (
    <details className="guide-group" open={open}>
      <summary className="guide-group__summary">
        <span className="guide-group__text">
          <span className="guide-group__heading">{heading}</span>
          <span className="guide-group__hint">{hint}</span>
        </span>
        <span className="guide-group__chevron">
          <ChevronDownIcon />
        </span>
      </summary>
      <div className="guide-group__body">{children}</div>
    </details>
  );
}

// The guide itself, the same in the popup on Home and on /instructions. The caller sets lang="..." around it.
export function InstructionsContent({ content, titleId, groupsOpen }: InstructionsContentProps) {
  const { guest, donors } = content;
  const { account, monthly, members } = donors;
  const phones = (text: string) => <TextWithOfficePhones text={text} joiner={content.phoneJoiner} />;
  const steps = (texts: Record<string, string>) => (
    <ol className="guide__steps">
      {Object.entries(texts).map(([key, text]) => (
        <li key={key}>{phones(text)}</li>
      ))}
    </ol>
  );
  const { stop } = members.steps;

  return (
    <>
      <h2 id={titleId} className="guide__title">
        {content.title}
      </h2>
      <p className="guide__subtitle">{content.subtitle}</p>

      <section className="guide__section">
        <h3 className="guide__heading">{guest.heading}</h3>
        {steps(guest.steps)}
      </section>

      <section className="guide__section">
        <h3 className="guide__heading">{donors.heading}</h3>
        <Group heading={account.heading} hint={content.openHint} open={groupsOpen}>
          {steps(account.steps)}
        </Group>
        <Group heading={monthly.heading} hint={content.openHint} open={groupsOpen}>
          {steps(monthly.steps)}
        </Group>
        <Group heading={members.heading} hint={content.openHint} open={groupsOpen}>
          <p className="guide__intro">{members.intro}</p>
          <ol className="guide__steps">
            <li>{members.steps.add}</li>
            <li>{members.steps.change}</li>
            <li>
              {stop.text}
              <ul className="guide__points">
                <li>{stop.points.unpaid}</li>
                <li>{stop.points.verified}</li>
                <li>{stop.points.pending}</li>
              </ul>
            </li>
            <li>{members.steps.restart}</li>
            <li>{members.steps.history}</li>
            <li>{members.steps.account}</li>
            <li>{members.steps.install}</li>
          </ol>
        </Group>
      </section>

      <p className="guide__footer">{phones(content.footer)}</p>
    </>
  );
}
