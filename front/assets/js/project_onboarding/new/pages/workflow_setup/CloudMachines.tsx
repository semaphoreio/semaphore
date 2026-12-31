import { getLocalProfile, type MachineProfile } from "./machineProfiles";
import type { AgentType } from "../../stores/workflow_setup/config";

interface Props {
  // An API-backed caller can supply a lookup over the loaded machine catalog.
  getProfile?: (type: string) => MachineProfile | undefined;
  machines: AgentType[];
  selectedType?: string;
  onSelect: (machine: AgentType) => void;
}

function imageNames(images: string[]) {
  const versions = [...images].sort();
  if (versions.every(image => /^ubuntu\d{4}$/.test(image))) {
    const ubuntu = versions.map(image => `${image.slice(6, 8)}.${image.slice(8)}`);
    return `Ubuntu ${ubuntu.join(` or `)}`;
  }
  if (versions.every(image => /^(macos-)?xcode\d/.test(image))) {
    return `Xcode ${versions.map(image => image.split(`xcode`)[1]).join(` or `)}`;
  }
  return versions.join(` or `);
}

function MachineCard({ machine, profile, selected, onSelect }: {
  profile: MachineProfile | undefined;
  machine: AgentType;
  selected: boolean;
  onSelect: Props[`onSelect`];
}) {
  const { type, platform, vcpu, ram, disk, available_os_images } = machine;
  const os = platform === `MAC` ? `macOS` : platform === `LINUX` ? `Linux` : platform;
  const resources = [
    Number(vcpu) > 0 && `${vcpu} ${Number(vcpu) === 1 ? `vCPU` : `vCPUs`}`,
    Number(ram) > 0 && `${ram} GB RAM`,
  ].filter(Boolean).join(` · `);

  return (
    <label className={`cloud-machine bg-white br3 pointer${selected ? ` is-selected` : ``}`}>
      <span className="flex items-start justify-between">
        <strong className="code">{type}</strong>
        <input type="radio" name="cloud-machine" value={type} checked={selected}
          onChange={() => onSelect(machine)}/>
      </span>
      <strong className="f4">{[os, profile?.architecture].filter(Boolean).join(` · `)}</strong>
      {resources && <span>{resources}</span>}
      {available_os_images?.length > 0 && <span>{imageNames(available_os_images)}</span>}
      {profile && (
        <span className="flex items-center justify-between">
          <span className="mr1">Docker environment</span>
          <span className={`b ph2 br-pill ${profile.docker ? `bg-washed-green dark-green` : `bg-lightest-gray`}`}>
            {profile.docker ? `Yes` : `No`}
          </span>
        </span>
      )}
      {Number(disk) > 0 && (
        <span className="cloud-machine-disk">
          <svg aria-hidden="true" width="17" height="17" viewBox="0 0 24 24" fill="none"
            stroke="currentColor" strokeWidth="1.7" strokeLinejoin="round">
            <path d="M2 13 5 5h14l3 8v6H2z M2 13h20 M5 16h2m2 0h2"/>
          </svg>
          {disk} GB disk
        </span>
      )}
    </label>
  );
}

export function CloudMachines({ machines, selectedType, onSelect, getProfile = getLocalProfile }: Props) {
  return (
    <section className="mv3" aria-labelledby="cloud-machines-title">
      <div className="flex flex-wrap items-center justify-between mb3">
        <h3 id="cloud-machines-title" className="f2 mv0 mr3">Cloud Machines</h3>
        <div className="flex flex-wrap f5">
          <a className="mr3" href="https://docs.semaphore.io/reference/machine-types" target="_blank" rel="noopener noreferrer">
            Machine specifications <span aria-hidden="true">↗</span>
          </a>
          <a href="https://semaphore.io/pricing" target="_blank" rel="noopener noreferrer">
            View pricing <span aria-hidden="true">↗</span>
          </a>
        </div>
      </div>
      <div className="cloud-machine-grid" role="radiogroup" aria-labelledby="cloud-machines-title">
        {machines.map(machine => (
          <MachineCard key={machine.type} machine={machine} selected={machine.type === selectedType}
            profile={getProfile(machine.type)} onSelect={onSelect}/>
        ))}
      </div>
    </section>
  );
}
