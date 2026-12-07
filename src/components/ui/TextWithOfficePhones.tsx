import { Fragment } from 'react';
import { copy } from '../../content/copy';
import { splitAtPhone } from '../../lib/officePhones';
import './ui.css';

// A sentence in which every {phone} becomes the Trust office numbers as tap-to-call links.
export function TextWithOfficePhones({ text }: { text: string }) {
  const { officeLabel, officePhones, officeJoiner } = copy.auth.contact;
  return (
    <>
      {splitAtPhone(text).map((part, index) => (
        <Fragment key={index}>
          {index > 0 &&
            officePhones.map((phone, position) => (
              <Fragment key={phone.tel}>
                {position > 0 && officeJoiner}
                <a className="office-phone" href={`tel:${phone.tel}`} title={officeLabel}>
                  {phone.display}
                </a>
              </Fragment>
            ))}
          {part}
        </Fragment>
      ))}
    </>
  );
}
