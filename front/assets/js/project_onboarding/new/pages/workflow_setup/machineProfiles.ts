export interface MachineProfile {
  architecture: string;
  docker: boolean;
}

// https://docs.semaphore.io/reference/machine-types
// Docker refers to the job environment, not the tools installed on the VM.
const profiles = new Map<string, MachineProfile>([
  [`f1`, { architecture: `x86_64`, docker: true }],
  [`r1`, { architecture: `ARM`, docker: false }],
  [`a2`, { architecture: `Apple Silicon`, docker: false }],
  [`e1`, { architecture: `x86_64`, docker: true }],
  [`e2`, { architecture: `x86_64`, docker: true }],
]);

export function getLocalProfile(type: string): MachineProfile | undefined {
  return profiles.get(type.split(`-`)[0]);
}
