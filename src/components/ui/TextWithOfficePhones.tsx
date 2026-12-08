import { Fragment } from 'react';
import { copy } from '../../content/copy';
import { splitAtPhone } from '../../lib/officePhones';
import './ui.css';

// A sentence in which every {phone} becomes the Trust office numbers as tap-to-call links.
// `joiner`: the word between the numbers, for a sentence that is not in English.
export function TextWithOfficePhones({ text, joiner }: { text: string; joiner?: string }) {
  const { officeLabel, officePhones, officeJoiner } = copy.auth.contact;
  return (
    <>
      {splitAtPhone(text).map((part, index) => (
        <Fragment key={index}>
          {index > 0 &&
            officePhones.map((phone, position) => (
              <Fragment key={phone.tel}>
                {position > 0 && (joiner ?? officeJoiner)}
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
