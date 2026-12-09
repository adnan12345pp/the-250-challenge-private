// The text of the "Instructions" guide, in English and Malayalam (decisions item 50). The one other place for
// user-facing text besides copy.ts. The Malayalam is a draft for the owner and the Trust to review, including the
// spelling of the Trust name.
// - Every step has a name, so a step missing in one language fails the typecheck.
// - A label in "quotes" is the label on the app's screen and stays in English in both languages; a test checks that
//   each one still exists in copy.ts.
// - {phone} becomes the Trust office numbers (components/ui/TextWithOfficePhones).
import type { GuideLanguage } from '../lib/instructions';

export interface GuideContent {
  title: string;
  subtitle: string;
  guest: {
    heading: string;
    steps: { home: string; scan: string; samePhone: string; monthly: string };
  };
  donors: {
    heading: string;
    account: { heading: string; steps: { form: string; shares: string } };
    monthly: {
      heading: string;
      steps: { login: string; status: string; pay: string; report: string; check: string; newMonth: string; notAccepted: string };
    };
    members: {
      heading: string;
      intro: string;
      steps: {
        add: string;
        change: string;
        stop: { text: string; points: { unpaid: string; verified: string; pending: string } };
        restart: string;
        history: string;
        account: string;
        install: string;
      };
    };
  };
  footer: string;
  close: string;
  openHint: string; // on a closed group
  phoneJoiner: string; // between the two office numbers
}

const en: GuideContent = {
  title: 'How to use The 250 Challenge',
  subtitle: 'A monthly giving drive of Al Athariya Educational Trust. One share is ₹250 a month.',
  guest: {
    heading: 'New here? (Guest)',
    steps: {
      home: 'On the Home page you can see how the campaign is going. Under "Contribute as Guest", choose or type an amount. The QR code for that amount then appears.',
      scan: 'Scan the QR with any UPI app (GPay, PhonePe, Paytm, BHIM and others) and pay. You can also pay to the UPI ID shown and type the amount yourself. Guest payments are not recorded or confirmed in this app.',
      samePhone: 'Paying from the same phone? Tap "Share QR" (if you see it) or "Save QR image", then scan the picture from your gallery in your UPI app. On iPhone, if the picture is not in Photos, tap "Copy" next to the UPI ID and pay to it.',
      monthly: 'Want to give every month? Tap "Register", choose your shares (1 share = ₹250 a month) and pay each month.',
    },
  },
  donors: {
    heading: 'For those who want to register or join with shares',
    account: {
      heading: 'A. Create your account',
      steps: {
        form: 'Tap "Register". Enter your full name (at least 3 letters), your 10-digit mobile number and a password (at least 6 characters, not a very common one), and type the password again. "Care of (C/o)" is the name of your father, husband or guardian, for example "Muhammed (Father)". It is optional.',
        shares: 'Choose your shares (1 share = ₹250 a month), tick the box to agree to the monthly amount, and tap "Continue".',
      },
    },
    monthly: {
      heading: 'B. Already registered: every month',
      steps: {
        login: 'Open the app. If you are logged in, your dashboard opens. If you are logged out, tap "Log In / Register" at the top, then log in with your mobile number and password. Forgot your password? Call the Trust office: {phone}. After checking who you are, they give you a temporary password, and you set a new one right after you log in.',
        status: `Your dashboard shows this month's status: "Not paid", "Pending" (waiting for the Trust office), "Verified" or "Rejected". With more than one member, pick one under "Choose a member" at the top.`,
        pay: 'Scan the QR on your dashboard with any UPI app. It already has the full amount for your shares; pay that full amount. Paying from the same phone? Tap "Share QR" (if you see it) or "Save QR image", then scan the picture from your gallery in your UPI app. On iPhone, if the picture is not in Photos, tap "Copy" next to the UPI ID and pay to it.',
        report: 'After paying, tap "Yes, I Paid" under "Did you pay?", then "Submit". Adding the 12-digit UPI transaction ID (UTR) is recommended but optional. Your report is sent only when you tap "Submit".',
        check: 'The Trust checks your payment against its account statement. When it is confirmed, the status changes to "Verified". This may take some time.',
        newMonth: `A new month starts on the 1st (Indian time). The status goes back to "Not paid" and you pay again. If you see "This month's payments open shortly.", try again a little later.`,
        // for the Trust to review: the last sentence is advice, not something the app does
        notAccepted: 'If a payment is not accepted, your dashboard and "Payment history" show the reason, and you can submit again. If you did pay, call the Trust office before paying again.',
      },
    },
    members: {
      heading: 'C. Members and settings (all in Settings)',
      intro: 'Open "Settings" at the top of your dashboard.',
      steps: {
        add: 'To add a family member, tap "Add a new member". Each member has their own shares and pays separately. One login can have up to 10 members.',
        change: `Choose the member. To change shares, use − and + under "Monthly shares", then tap "Save change" ("Change shares" on the dashboard brings you there). If this month's payment is already submitted, the change starts next month. To correct the name or C/o, tap "Edit details".`,
        stop: {
          text: 'To stop contributing for a member, choose the member, tap "Deactivate this member", then "Yes, deactivate".',
          points: {
            unpaid: 'Not paid this month (or rejected): stops now; those shares become free for others.',
            verified: 'This month "Verified": stops from next month; until then you can tap "Cancel deactivation".',
            pending: 'Payment still "Pending": you can stop only after it is verified or rejected.',
          },
        },
        restart: 'To start again, tap "Reactivate this member". It counts from the current month, so that month is due again, and only if shares are available.',
        history: '"Payment history" shows the payments you submitted, including past ones of stopped members: "Waiting for review", "Verified", "Rejected" or "Reversed". You can choose a month or a member.',
        account: 'You can change your password and log out in Settings.',
        install: 'To put the app on your phone, use the "Install app" card in Settings and follow what it says (iPhone: Share, then Add to Home Screen). The card disappears in the installed app. On iPhone, log in once inside the installed app.',
      },
    },
  },
  footer: 'Need help? Call the Trust office: {phone}.',
  close: 'Close',
  openHint: 'Tap to open',
  phoneJoiner: ' or ',
};

const ml: GuideContent = {
  title: 'The 250 Challenge എങ്ങനെ ഉപയോഗിക്കാം',
  subtitle: 'അൽ അഥരിയ്യ എജ്യുക്കേഷണൽ ട്രസ്റ്റിന്റെ പ്രതിമാസ ദാന പദ്ധതിയാണിത്. ഒരു ഷെയർ മാസം ₹250 ആണ്.',
  guest: {
    heading: 'പുതിയ ആളാണോ? (അതിഥി)',
    steps: {
      home: 'ഹോം പേജിൽ കാമ്പയിൻ എത്രത്തോളം എത്തി എന്ന് കാണാം. "Contribute as Guest" എന്ന ഭാഗത്ത് തുക തിരഞ്ഞെടുക്കുകയോ ടൈപ്പ് ചെയ്യുകയോ ചെയ്യുക. അപ്പോൾ ആ തുകയുടെ QR കോഡ് കാണും.',
      scan: 'ഏതെങ്കിലും UPI ആപ്പ് (GPay, PhonePe, Paytm, BHIM തുടങ്ങിയവ) ഉപയോഗിച്ച് QR സ്കാൻ ചെയ്ത് പണമടയ്ക്കുക. കാണിച്ചിരിക്കുന്ന UPI ID-ലേക്ക് തുക സ്വയം ടൈപ്പ് ചെയ്തും അടയ്ക്കാം. അതിഥിയായി നൽകുന്ന പണം ഈ ആപ്പിൽ രേഖപ്പെടുത്തുകയോ സ്ഥിരീകരിക്കുകയോ ചെയ്യുന്നില്ല.',
      samePhone: 'ഒരേ ഫോണിൽ നിന്നാണോ അടയ്ക്കുന്നത്? "Share QR" (കാണുന്നുണ്ടെങ്കിൽ) അല്ലെങ്കിൽ "Save QR image" അമർത്തുക. എന്നിട്ട് UPI ആപ്പിൽ ഗാലറിയിലെ ആ ചിത്രം സ്കാൻ ചെയ്യുക. iPhone-ൽ ചിത്രം Photos-ൽ കാണുന്നില്ലെങ്കിൽ UPI ID-യുടെ അടുത്തുള്ള "Copy" അമർത്തി അതിലേക്ക് അടയ്ക്കുക.',
      monthly: 'എല്ലാ മാസവും നൽകാൻ താൽപര്യമുണ്ടോ? "Register" അമർത്തി ഷെയറുകൾ തിരഞ്ഞെടുക്കുക (1 ഷെയർ = മാസം ₹250). എല്ലാ മാസവും പേയ്‌മെന്റ് ചെയ്യുക.',
    },
  },
  donors: {
    heading: 'രജിസ്റ്റർ ചെയ്യാൻ ഉദ്ദേശിക്കുന്നവർക്കും ഷെയറിൽ ചേരാൻ താൽപര്യമുള്ളവർക്കും',
    account: {
      heading: 'എ. അക്കൗണ്ട് തുടങ്ങാൻ',
      steps: {
        form: '"Register" അമർത്തുക. നിങ്ങളുടെ മുഴുവൻ പേര് (കുറഞ്ഞത് 3 അക്ഷരം), 10 അക്ക മൊബൈൽ നമ്പർ, പാസ്‌വേഡ് (കുറഞ്ഞത് 6 അക്ഷരം, എളുപ്പം ഊഹിക്കാവുന്നത് പാടില്ല) എന്നിവ നൽകി പാസ്‌വേഡ് ഒരിക്കൽ കൂടി ടൈപ്പ് ചെയ്യുക. "Care of (C/o)" എന്നാൽ അച്ഛൻ, ഭർത്താവ് അല്ലെങ്കിൽ രക്ഷാകർത്താവിന്റെ പേരാണ്, ഉദാഹരണം: "Muhammed (Father)". ഇത് നിർബന്ധമല്ല.',
        shares: 'എത്ര ഷെയർ വേണമെന്ന് തിരഞ്ഞെടുക്കുക (1 ഷെയർ = മാസം ₹250). മാസത്തുക സമ്മതിക്കുന്ന ബോക്സിൽ ടിക്ക് ചെയ്ത് "Continue" അമർത്തുക.',
      },
    },
    monthly: {
      heading: 'ബി. ഇതിനകം ചേർന്നവർക്ക്: എല്ലാ മാസവും',
      steps: {
        login: 'ആപ്പ് തുറക്കുക. ലോഗിൻ നിലവിലുണ്ടെങ്കിൽ നേരെ ഡാഷ്ബോർഡ് തുറക്കും. ലോഗൗട്ട് ആയെങ്കിൽ മുകളിലുള്ള "Log In / Register" അമർത്തി മൊബൈൽ നമ്പറും പാസ്‌വേഡും ഉപയോഗിച്ച് ലോഗിൻ ചെയ്യുക. പാസ്‌വേഡ് മറന്നെങ്കിൽ ട്രസ്റ്റ് ഓഫീസിൽ വിളിക്കുക: {phone}. നിങ്ങൾ ആരാണെന്ന് ഉറപ്പാക്കിയ ശേഷം അവർ ഒരു താൽക്കാലിക പാസ്‌വേഡ് തരും. ലോഗിൻ ചെയ്ത ഉടനെ പുതിയ പാസ്‌വേഡ് സെറ്റ് ചെയ്യണം.',
        status: 'ഈ മാസത്തെ അവസ്ഥ ഡാഷ്ബോർഡിൽ കാണാം: "Not paid", "Pending" (ട്രസ്റ്റ് ഓഫീസിന്റെ പരിശോധന കാത്തിരിക്കുന്നു), "Verified" അല്ലെങ്കിൽ "Rejected". ഒന്നിലധികം അംഗങ്ങളുണ്ടെങ്കിൽ മുകളിലുള്ള "Choose a member"-ൽ നിന്ന് അംഗത്തെ തിരഞ്ഞെടുക്കുക.',
        pay: 'ഡാഷ്ബോർഡിലെ QR ഏതെങ്കിലും UPI ആപ്പ് ഉപയോഗിച്ച് സ്കാൻ ചെയ്യുക. നിങ്ങളുടെ ഷെയറുകൾക്കുള്ള മുഴുവൻ തുകയും അതിലുണ്ട്; ആ തുക മുഴുവനായി അടയ്ക്കുക. ഒരേ ഫോണിൽ നിന്നാണോ അടയ്ക്കുന്നത്? "Share QR" (കാണുന്നുണ്ടെങ്കിൽ) അല്ലെങ്കിൽ "Save QR image" അമർത്തുക. എന്നിട്ട് UPI ആപ്പിൽ ഗാലറിയിലെ ആ ചിത്രം സ്കാൻ ചെയ്യുക. iPhone-ൽ ചിത്രം Photos-ൽ കാണുന്നില്ലെങ്കിൽ UPI ID-യുടെ അടുത്തുള്ള "Copy" അമർത്തി അതിലേക്ക് അടയ്ക്കുക.',
        report: 'പണമടച്ച ശേഷം "Did you pay?" എന്നതിന് താഴെയുള്ള "Yes, I Paid" അമർത്തുക, പിന്നെ "Submit". 12 അക്ക UPI ട്രാൻസാക്ഷൻ ID (UTR) നൽകുന്നത് നല്ലതാണ്, പക്ഷേ നിർബന്ധമല്ല. "Submit" അമർത്തിയാൽ മാത്രമേ നിങ്ങളുടെ വിവരം അയയ്ക്കപ്പെടൂ.',
        check: 'ട്രസ്റ്റ് അവരുടെ അക്കൗണ്ട് സ്റ്റേറ്റ്‌മെന്റുമായി ഒത്തുനോക്കും. സ്ഥിരീകരിച്ചാൽ അവസ്ഥ "Verified" ആകും. ഇതിന് കുറച്ച് സമയം എടുത്തേക്കാം.',
        newMonth: `ഓരോ മാസവും 1-ാം തീയതി (ഇന്ത്യൻ സമയം) പുതിയ മാസം തുടങ്ങും. അപ്പോൾ അവസ്ഥ വീണ്ടും "Not paid" ആകും, വീണ്ടും പണമടയ്ക്കണം. "This month's payments open shortly." എന്ന് കണ്ടാൽ അൽപസമയം കഴിഞ്ഞ് നോക്കുക.`,
        // for the Trust to review: the last sentence is advice, not something the app does
        notAccepted: 'ഒരു പേയ്‌മെന്റ് സ്വീകരിക്കാതിരുന്നാൽ കാരണം ഡാഷ്ബോർഡിലും "Payment history"-യിലും കാണാം; വീണ്ടും സമർപ്പിക്കാം. നിങ്ങൾ പണം അടച്ചിരുന്നെങ്കിൽ, വീണ്ടും അടയ്ക്കുന്നതിന് മുമ്പ് ട്രസ്റ്റ് ഓഫീസിൽ വിളിക്കുക.',
      },
    },
    members: {
      heading: 'സി. അംഗങ്ങളും സെറ്റിങ്സും (Settings-ൽ)',
      intro: 'ഡാഷ്ബോർഡിന് മുകളിലുള്ള "Settings" തുറക്കുക.',
      steps: {
        add: 'കുടുംബാംഗങ്ങളെ ചേർക്കാൻ "Add a new member" അമർത്തുക. ഓരോ അംഗത്തിനും സ്വന്തം ഷെയറുകളും പേയ്‌മെന്റും ഉണ്ടാകും. ഒരു ലോഗിനിൽ പരമാവധി 10 അംഗങ്ങൾ.',
        change: 'അംഗത്തെ തിരഞ്ഞെടുക്കുക. ഷെയർ മാറ്റാൻ "Monthly shares"-ന് താഴെയുള്ള − , + ഉപയോഗിച്ച് "Save change" അമർത്തുക (ഡാഷ്ബോർഡിലെ "Change shares" നിങ്ങളെ ഇവിടെ എത്തിക്കും). ഈ മാസത്തെ പേയ്‌മെന്റ് സമർപ്പിച്ചു കഴിഞ്ഞെങ്കിൽ മാറ്റം അടുത്ത മാസം മുതലാണ്. പേരോ C/o-യോ തിരുത്താൻ "Edit details" അമർത്തുക.',
        stop: {
          text: 'ഒരു അംഗത്തിന്റെ പണമടയ്ക്കൽ നിർത്താൻ അംഗത്തെ തിരഞ്ഞെടുത്ത് "Deactivate this member", പിന്നെ "Yes, deactivate" അമർത്തുക.',
          points: {
            unpaid: 'ഈ മാസം അടച്ചിട്ടില്ലെങ്കിൽ (അല്ലെങ്കിൽ നിരസിച്ചതാണെങ്കിൽ): ഉടൻ നിൽക്കും; ആ ഷെയറുകൾ മറ്റുള്ളവർക്ക് ലഭ്യമാകും.',
            verified: 'ഈ മാസം "Verified" ആണെങ്കിൽ: അടുത്ത മാസം മുതൽ നിൽക്കും; അതുവരെ "Cancel deactivation" അമർത്താം.',
            pending: 'പേയ്‌മെന്റ് "Pending" ആണെങ്കിൽ: സ്ഥിരീകരിക്കുകയോ നിരസിക്കുകയോ ചെയ്ത ശേഷമേ നിർത്താൻ കഴിയൂ.',
          },
        },
        restart: 'വീണ്ടും തുടങ്ങാൻ "Reactivate this member" അമർത്തുക. നിലവിലെ മാസം മുതൽ ബാധകമാകും, ആ മാസത്തെ തുക അടയ്ക്കണം. ഷെയറുകൾ ഒഴിവുണ്ടെങ്കിൽ മാത്രമേ കഴിയൂ.',
        history: '"Payment history"-യിൽ നിങ്ങൾ സമർപ്പിച്ച പേയ്‌മെന്റുകൾ കാണാം, നിർത്തിയ അംഗങ്ങളുടേത് ഉൾപ്പെടെ: "Waiting for review", "Verified", "Rejected" അല്ലെങ്കിൽ "Reversed". മാസമോ അംഗമോ തിരഞ്ഞെടുക്കാം.',
        account: 'Settings-ൽ നിന്ന് പാസ്‌വേഡ് മാറ്റാനും ലോഗൗട്ട് ചെയ്യാനും കഴിയും.',
        install: 'ആപ്പ് ഫോണിൽ ചേർക്കാൻ Settings-ലെ "Install app" കാർഡിൽ പറയുന്നത് ചെയ്യുക (iPhone: Share, പിന്നെ Add to Home Screen). ഇൻസ്റ്റാൾ ചെയ്ത ആപ്പിൽ ഈ കാർഡ് കാണില്ല. iPhone-ൽ ഇൻസ്റ്റാൾ ചെയ്ത ആപ്പിൽ ഒരിക്കൽ ലോഗിൻ ചെയ്യണം.',
      },
    },
  },
  footer: 'സഹായം വേണോ? ട്രസ്റ്റ് ഓഫീസിൽ വിളിക്കുക: {phone}',
  close: 'അടയ്ക്കുക',
  openHint: 'തുറക്കാൻ അമർത്തുക',
  phoneJoiner: ' അല്ലെങ്കിൽ ',
};

export const guideContent: Record<GuideLanguage, GuideContent> = { en, ml };

// each name is written in its own language
export const guideLanguages: readonly { id: GuideLanguage; label: string }[] = [
  { id: 'en', label: 'English' },
  { id: 'ml', label: 'മലയാളം' },
];
