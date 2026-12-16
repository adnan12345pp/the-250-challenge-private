import trustHero from '../../assets/trust-hero.webp';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';

export function CampaignCard() {
  return (
    <Card aria-labelledby="campaign-title">
      <div className="campaign__media">
        <img className="campaign__img" src={trustHero} alt="" decoding="async" />
      </div>
      <h1 id="campaign-title" className="campaign__title">
        {copy.campaign.title}
      </h1>
      <p className="campaign__pricing">{copy.campaign.pricing}</p>
      <p className="campaign__body">{copy.campaign.body1}</p>
      <p className="campaign__body">{copy.campaign.body2}</p>
    </Card>
  );
}
