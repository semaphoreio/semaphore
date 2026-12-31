import { expect } from "chai";
import { render } from "preact";
import type { AgentType } from "../../stores/workflow_setup/config";
import { createEnvironmentStore } from "../../stores/workflow_setup/environment";
import { CloudMachines } from "./CloudMachines";

const linux: AgentType = {
  type: `f1-standard-2`, platform: `LINUX`, state: `enabled`,
  vcpu: `2`, ram: `8`, disk: `45`, available_os_images: [`ubuntu2404`, `ubuntu2204`],
};

describe(`CloudMachines`, () => {
  let root: HTMLElement;
  beforeEach(() => {
    root = document.body.appendChild(document.createElement(`div`));
  });

  function mount(...machines: AgentType[]) {
    const store = createEnvironmentStore();
    store.setSelectedAgentType(machines[0]);
    const draw = () => render(
      <CloudMachines machines={machines} selectedType={store.state.selectedAgentType.type}
        onSelect={store.setSelectedAgentType}/>, root);
    store.subscribe(draw);
    draw();
    return store;
  }

  afterEach(() => {
    render(null, root);
    root.remove();
  });


  it(`uses the organization's resources and images without changing their order`, () => {
    const images = [`ubuntu2404`, `ubuntu2204`];
    mount({ ...linux, disk: `55`, ram: `12`, available_os_images: images });
    for (const text of [`f1-standard-2`, `Linux · x86_64`, `2 vCPUs · 12 GB RAM`, `55 GB disk`,
      `Ubuntu 22.04 or 24.04`, `Docker environment`, `Yes`]) {
      expect(root.textContent).to.include(text);
    }
    expect(images).to.deep.equal([`ubuntu2404`, `ubuntu2204`]);
    expect(root.textContent).not.to.match(/Intel|NVMe|Details|\/min|host load/);
  });

  it(`links to the machine reference and pricing once per grid`, () => {
    mount(linux, { ...linux, type: `r1-standard-2` });
    expect(root.querySelector(`h3`).textContent).to.equal(`Cloud Machines`);
    const links = Array.from(root.querySelectorAll(`a`));
    expect(links.map(link => link.href)).to.deep.equal([
      `https://docs.semaphore.io/reference/machine-types`, `https://semaphore.io/pricing`,
    ]);
    for (const link of links) {
      expect(link.target).to.equal(`_blank`);
      expect(link.rel).to.include(`noopener`);
    }
  });

  it(`keeps image availability and YAML in sync when selecting another machine`, () => {
    const mac = { ...linux, type: `a2-standard-4`, platform: `MAC`, available_os_images: [`macos-xcode26`, `macos-xcode27`] };
    const arm = { ...linux, type: `r1-standard-4`, available_os_images: [`ubuntu2404`], vcpu: `4` };
    const store = mount(mac, arm);
    const [apple, linuxArm] = Array.from(root.querySelectorAll(`label`));
    expect(apple.textContent).to.include(`macOS · Apple Silicon`).and.include(`Xcode 26 or 27`).and.include(`No`);
    expect(linuxArm.textContent).to.include(`Linux · ARM`).and.include(`Ubuntu 24.04`).and.include(`No`);
    expect(linuxArm.textContent).not.to.include(`22.04`);
    linuxArm.click();
    expect(root.querySelectorAll(`:checked`)).to.have.length(1);
    expect(linuxArm.querySelector(`input`).checked).to.equal(true);
    expect(store.state.yamlContent).to.include(`type: r1-standard-4`);
    expect(store.state.selectedAgentType.available_os_images).to.deep.equal([`ubuntu2404`]);
  });

  it(`shows architecture and Docker support for legacy Linux generations`, () => {
    mount({ ...linux, type: `e1-standard-2` }, { ...linux, type: `e2-standard-4` });
    root.querySelectorAll(`label`).forEach(card => {
      expect(card.textContent).to.include(`Linux · x86_64`).and.include(`Yes`);
    });
  });

  it(`keeps an unfamiliar generation selectable with only its backend data`, () => {
    const store = mount(linux, { ...linux, type: `f2-standard-2`, available_os_images: [`custom-os`] });
    const card = root.querySelectorAll(`label`)[1];
    for (const text of [`f2-standard-2`, `Linux`, `2 vCPUs · 8 GB RAM`, `45 GB disk`, `custom-os`]) {
      expect(card.textContent).to.include(text);
    }
    expect(card.textContent).not.to.match(/Docker|x86|ARM|Unknown|unavailable/);
    card.click();
    expect(store.state.yamlContent).to.include(`type: f2-standard-2`);
  });

  it(`does not invent missing backend values`, () => {
    mount({ ...linux, type: `new-<img>`, platform: `OTHER`, available_os_images: [], disk: `??`, vcpu: `1` });
    expect(root.textContent).to.include(`new-<img>`).and.include(`OTHER`).and.include(`1 vCPU · 8 GB RAM`);
    expect(root.querySelector(`img`)).to.equal(null);
    expect(root.textContent).not.to.match(/Ubuntu|disk|NaN|\?\?/);
  });
});
