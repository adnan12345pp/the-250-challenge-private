// The Trust office numbers inside a sentence (decisions item 45). The texts mark the place with {phone}.
export interface OfficePhone {
  display: string;
  tel: string;
}

// The text around every {phone}: one part more than there are placeholders. The numbers go between the parts.
export function splitAtPhone(template: string): string[] {
  return template.split('{phone}');
}

// For places that can only hold a string (a form field hint).
export function officePhonesText(phones: readonly OfficePhone[], joiner: string): string {
  return phones.map((phone) => phone.display).join(joiner);
}
