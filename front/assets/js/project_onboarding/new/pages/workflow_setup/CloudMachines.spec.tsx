import { expect } from "chai";
import { render } from "preact";
import type { AgentType } from "../../stores/workflow_setup/config";
import { createEnvironmentStore, type Store } from "../../stores/workflow_setup/environment";
import { CloudMachines } from "./CloudMachines";

describe(`CloudMachines`, () => {
  let root: HTMLElement;
  let store: Store;
  let linux: AgentType;

  beforeEach(() => {
    root = document.body.appendChild(document.createElement(`div`));
    store = createEnvironmentStore();
    linux = {
      type: `f1-standard-2`, platform: `LINUX`, state: `enabled`,
      vcpu: `2`, ram: `8`, disk: `45`, available_os_images: [`ubuntu2404`, `ubuntu2204`],
    };
  });

  function mount(...machines: AgentType[]) {
    store.setSelectedAgentType(machines[0]);
    const draw = () => render(
      <CloudMachines machines={machines} selectedType={store.state.selectedAgentType.type}
        onSelect={store.setSelectedAgentType}/>, root);
    store.subscribe(draw);
    draw();
  }

  afterEach(() => {
    render(null, root);
    root.remove();
  });

  describe(`with the organization's Linux machine`, () => {
    beforeEach(() => {
      mount({ ...linux, disk: `55`, ram: `12` });
    });

    it(`shows the machine type`, () => {
      expect(root.textContent).to.include(`f1-standard-2`);
    });

    it(`identifies the Linux architecture`, () => {
      expect(root.textContent).to.include(`Linux · x86_64`);
    });

    it(`uses the organization's CPU and memory values`, () => {
      expect(root.textContent).to.include(`2 vCPUs · 12 GB RAM`);
    });

    it(`uses the organization's disk capacity`, () => {
      expect(root.textContent).to.include(`55 GB disk`);
    });

    it(`labels support for custom Docker images for jobs`, () => {
      expect(root.textContent).to.include(`Supports custom Docker images for jobs`);
    });

    it(`indicates support for custom Docker images for jobs`, () => {
      expect(root.textContent).to.include(`Yes`);
    });

    it(`omits unverified hardware details, pricing and load`, () => {
      expect(root.textContent).not.to.match(/Intel|NVMe|Details|\/min|host load/);
    });

    it(`shows Ubuntu versions in ascending order`, () => {
      expect(root.textContent).to.include(`Ubuntu 22.04 or 24.04`);
    });

    it(`preserves the original image order`, () => {
      expect(linux.available_os_images).to.deep.equal([`ubuntu2404`, `ubuntu2204`]);
    });
  });

  describe(`with capacities already expressed in GB`, () => {
    beforeEach(() => {
      mount({ ...linux, ram: `4 GB`, disk: `35 GB` });
    });

    it(`shows RAM with a single unit`, () => {
      expect(root.textContent).to.include(`4 GB RAM`);
    });

    it(`shows disk space with a single unit`, () => {
      expect(root.textContent).to.include(`35 GB disk`);
    });
  });

  describe(`with missing capacities`, () => {
    beforeEach(() => {
      mount({ ...linux, ram: `??`, disk: `` });
    });

    it(`omits unavailable capacities`, () => {
      expect(root.textContent).not.to.match(/GB|RAM|disk/);
    });
  });

  describe(`with Apple and ARM machines`, () => {
    let apple: HTMLLabelElement;
    let arm: HTMLLabelElement;
    let heading: HTMLHeadingElement;
    let links: HTMLAnchorElement[];

    beforeEach(() => {
      mount(
        { ...linux, type: `a2-standard-4`, platform: `MAC`, available_os_images: [`macos-xcode26`, `macos-xcode27`] },
        { ...linux, type: `r1-standard-4`, available_os_images: [`ubuntu2404`], vcpu: `4` }
      );
      [apple, arm] = Array.from(root.querySelectorAll(`label`));
      heading = root.querySelector(`h3`);
      links = Array.from(root.querySelectorAll(`a`));
    });

    it(`labels the grid Cloud Machines`, () => {
      expect(heading.textContent).to.equal(`Cloud Machines`);
    });

    it(`shares two links across the grid`, () => {
      expect(links).to.have.length(2);
    });

    for (const [index, name, label, url] of [
      [0, `specifications`, `Machine specifications`, `https://docs.semaphore.io/reference/machine-types`],
      [1, `pricing`, `View pricing`, `https://semaphore.io/pricing`],
    ] as const) {
      describe(`the ${name} link`, () => {
        it(`displays the label "${label}"`, () => {
          expect(links[index].textContent).to.include(label);
        });

        it(`points to the ${name} page`, () => {
          expect(links[index].href).to.equal(url);
        });

        it(`opens in a new tab`, () => {
          expect(links[index].target).to.equal(`_blank`);
        });

        it(`prevents access to the opener`, () => {
          expect(links[index].rel).to.include(`noopener`);
        });
      });
    }

    it(`identifies the Apple Silicon machine`, () => {
      expect(apple.textContent).to.include(`macOS · Apple Silicon`);
    });

    it(`lists both available Xcode versions`, () => {
      expect(apple.textContent).to.include(`Xcode 26 or 27`);
    });

    it(`indicates that the Apple machine cannot use custom Docker images for jobs`, () => {
      expect(apple.textContent).to.include(`No`);
    });

    it(`identifies the Linux ARM machine`, () => {
      expect(arm.textContent).to.include(`Linux · ARM`);
    });

    it(`shows the available ARM image`, () => {
      expect(arm.textContent).to.include(`Ubuntu 24.04`);
    });

    it(`indicates that the ARM machine cannot use custom Docker images for jobs`, () => {
      expect(arm.textContent).to.include(`No`);
    });

    it(`omits Ubuntu 22.04 when absent from the ARM catalog`, () => {
      expect(arm.textContent).not.to.include(`22.04`);
    });

    describe(`after selecting the ARM machine`, () => {
      let selected: NodeListOf<HTMLInputElement>;
      let armInput: HTMLInputElement;

      beforeEach(() => {
        arm.click();
        selected = root.querySelectorAll(`input:checked`);
        armInput = arm.querySelector(`input`);
      });

      it(`checks only one radio button`, () => {
        expect(selected).to.have.length(1);
      });

      it(`checks the ARM radio button`, () => {
        expect(selected[0]).to.equal(armInput);
      });

      it(`updates the machine type in the YAML`, () => {
        expect(store.state.yamlContent).to.include(`type: r1-standard-4`);
      });

      it(`stores the selected machine's images`, () => {
        expect(store.state.selectedAgentType.available_os_images).to.deep.equal([`ubuntu2404`]);
      });
    });
  });

  describe(`with legacy Linux machines`, () => {
    let cards: NodeListOf<HTMLLabelElement>;

    beforeEach(() => {
      mount({ ...linux, type: `e1-standard-2` }, { ...linux, type: `e2-standard-4` });
      cards = root.querySelectorAll(`label`);
    });

    for (const [index, type] of [`e1-standard-2`, `e2-standard-4`].entries()) {
      describe(type, () => {
        it(`shows the legacy machine type`, () => {
          expect(cards[index].textContent).to.include(type);
        });

        it(`shows the Linux architecture`, () => {
          expect(cards[index].textContent).to.include(`Linux · x86_64`);
        });

        it(`indicates support for custom Docker images for jobs`, () => {
          expect(cards[index].textContent).to.include(`Yes`);
        });
      });
    }
  });

  describe(`with a machine whose generation is missing from the local profile map`, () => {
    let card: HTMLLabelElement;

    beforeEach(() => {
      mount(linux, { ...linux, type: `f2-standard-2`, available_os_images: [`custom-os`] });
      card = root.querySelectorAll(`label`)[1];
    });

    it(`shows the machine type from the API`, () => {
      expect(card.textContent).to.include(`f2-standard-2`);
    });

    it(`shows the platform from the API`, () => {
      expect(card.textContent).to.include(`Linux`);
    });

    it(`shows the custom OS image from the API`, () => {
      expect(card.textContent).to.include(`custom-os`);
    });

    it(`shows the CPU and memory from the API`, () => {
      expect(card.textContent).to.include(`2 vCPUs · 8 GB RAM`);
    });

    it(`shows the disk capacity from the API`, () => {
      expect(card.textContent).to.include(`45 GB disk`);
    });

    it(`omits profile details and placeholder labels`, () => {
      expect(card.textContent).not.to.match(/Docker|x86|ARM|Unknown|unavailable/);
    });

    describe(`after selecting the machine`, () => {
      beforeEach(() => {
        card.click();
      });

      it(`uses the selected type in the YAML`, () => {
        expect(store.state.yamlContent).to.include(`type: f2-standard-2`);
      });
    });
  });
});
