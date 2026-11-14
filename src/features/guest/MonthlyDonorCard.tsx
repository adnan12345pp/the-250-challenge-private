import { Link } from 'react-router';
import { copy } from '../../content/copy';

export function MonthlyDonorCard() {
  return (
    <section className="card monthly" aria-labelledby="monthly-title">
      <h2 id="monthly-title" className="monthly__title">
        {copy.monthly.title}
      </h2>
      <p className="monthly__body">{copy.monthly.body}</p>
      <Link className="btn btn--block monthly__register" to="/signup">
        {copy.monthly.register}
      </Link>
      <Link className="monthly__login" to="/login">
        {copy.monthly.login}
      </Link>
    </section>
  );
}
