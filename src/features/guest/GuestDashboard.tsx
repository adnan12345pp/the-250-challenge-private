import trustEducation from '../../assets/trust-education.webp';
import { BottomNav } from '../../components/ui/BottomNav';
import { copy } from '../../content/copy';
import { useAuth } from '../auth/useAuth';
import { InstallCard } from '../install/InstallCard';
import { InstructionsEntry } from '../instructions/InstructionsEntry';
import { CampaignCard } from './CampaignCard';
import { ContributeCard } from './ContributeCard';
import { GuestFooter } from './GuestFooter';
import { GuestHeader } from './GuestHeader';
import { useGuestUpi } from './hooks';
import { MonthlyDonorCard } from './MonthlyDonorCard';
import { PublicStatsSection } from './PublicStatsSection';
import './guest.css';

export function GuestDashboard() {
  const upi = useGuestUpi();
  const auth = useAuth();
  const signedIn = auth.status === 'signedIn';

  return (
    <>
      <GuestHeader />
      <div className="guest-page page-shell">
        <main className="guest-main">
          <InstructionsEntry />
          <CampaignCard />
          <InstallCard placement="quick" />
          <PublicStatsSection />
          <figure className="card trust-visual">
            <img className="trust-visual__img" src={trustEducation} alt={copy.brand.trustName} decoding="async" />
            <figcaption className="trust-visual__caption">
              <span className="trust-visual__name">{copy.footer.name}</span>
              <span className="trust-visual__tag">{copy.campaign.pricing}</span>
            </figcaption>
          </figure>
          <ContributeCard upi={upi.state} onRetryUpi={upi.reload} />
          {!signedIn && <MonthlyDonorCard />}
        </main>
        <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}
