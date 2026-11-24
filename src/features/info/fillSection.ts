import { copy, fill } from '../../content/copy';

export interface InfoSection {
  heading: string;
  paragraphs: readonly string[];
}

// The Trust office number is the one value that is filled into the text of the reading pages.
export function fillSection(section: InfoSection): InfoSection {
  return {
    heading: section.heading,
    paragraphs: section.paragraphs.map((text) => fill(text, { phone: copy.auth.contact.officePhone })),
  };
}
