import { BottomNav } from '../../components/ui/BottomNav';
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

  return (
    <>
      <div className="guest-page page-shell">
      <GuestHeader />
      <main className="guest-main">
        <InstructionsEntry />
        <CampaignCard />
        <InstallCard placement="quick" />
        <PublicStatsSection />
        <ContributeCard upi={upi.state} onRetryUpi={upi.reload} />
        <MonthlyDonorCard />
      </main>
      <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}
