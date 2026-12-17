import type { FC } from 'react';
import { Entity, EntityList, ExternalLink } from '@/components';

// Each entry is a host and path. The link adds the https scheme, and the
// visible text omits it.
const profiles = [
  'hackerone.com/seanmizen',
  'bugcrowd.com/h/seanmizen',
  'github.com/seanmizen',
  'codeberg.org/seanmizen',
];

const Security: FC = () => {
  return (
    <EntityList>
      {profiles.map((profile) => (
        <Entity key={profile}>
          <ExternalLink href={`https://${profile}`}>{profile}</ExternalLink>
        </Entity>
      ))}
    </EntityList>
  );
};

export { Security };
