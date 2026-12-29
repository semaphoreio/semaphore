import "../spec_dom";
import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";
import { AddonsPage } from "./addons_page";
import * as stores from "../stores";
import * as types from "../types";

const reason = `This tier is not available for self-service. Contact support to change it.`;

const groups = {
  groups: [
    {
      name: `support`,
      display_name: `Support Plans`,
      type: `exclusive`,
      disabling_is_final: false,
      on_cooldown: false,
      addons: [
        { name: `support-tier-1`, display_name: `Basic`, price: `$50.00/mo`, enabled: false, modifiable: true, self_service: true },
      ],
    },
  ],
};

const lockedGroups = {
  groups: [
    {
      ...groups.groups[0],
      addons: groups.groups[0].addons.map((addon) => ({ ...addon, modifiable: false })),
    },
  ],
};

const planWithFlags = (flags: string[]) => types.Spendings.Plan.fromJSON({
  display_name: `The Plan`,
  slug: `basic`,
  details: [],
  charging_type: `none`,
  flags,
  suspensions: [],
  payment_method_url: `https://payments.example/add`,
});

const respond = (body: unknown) => Promise.resolve({ json: () => Promise.resolve(body) });

const flush = () => act(async () => {
  await new Promise((resolve) => setTimeout(resolve, 0));
});

describe(`AddonsPage`, () => {
  let root: HTMLElement;
  let originalFetch: typeof globalThis.fetch;

  beforeEach(() => {
    originalFetch = globalThis.fetch;
    root = document.body.appendChild(document.createElement(`div`));
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    globalThis.fetch = originalFetch;
  });

  test(`shows the reason billing gives for refusing an update`, async () => {
    globalThis.fetch = ((_url: string, init?: RequestInit) =>
      init?.method === `POST` ? respond({ ok: false, error: reason }) : respond(groups)) as any;

    const config = {
      addonsUrl: `http://localhost/billing/addons.json`,
      updateAddonUrl: `http://localhost/billing/update_addon.json`,
    } as stores.Config.State;

    await act(() => {
      render(<stores.Config.Context.Provider value={config}><AddonsPage/></stores.Config.Context.Provider>, root);
    });
    await flush();

    const basic = Array.from(root.querySelectorAll(`label`))
      .find((l) => l.textContent.includes(`Basic`))
      .querySelector(`input`);
    await act(() => { basic.click(); });

    const save = Array.from(root.querySelectorAll(`button`)).find((b) => b.textContent === `Save`);
    await act(() => { save.click(); });
    await flush();

    expect(root.textContent).to.contain(reason);
  });

  describe(`on The Plan`, () => {
    const renderWith = async (plan: types.Spendings.Plan, isBillingManager: boolean) => {
      globalThis.fetch = (() => respond(lockedGroups)) as any;

      const config = {
        addonsUrl: `http://localhost/billing/addons.json`,
        updateAddonUrl: `http://localhost/billing/update_addon.json`,
        isBasicPlan: true,
        isBillingManager,
      } as stores.Config.State;

      const spendings = {
        state: { ...stores.Spendings.EmptyState, currentSpending: { plan } as types.Spendings.Spending },
        dispatch: () => undefined,
      };

      await act(() => {
        render(
          <stores.Config.Context.Provider value={config}>
            <stores.Spendings.Context.Provider value={spendings}>
              <AddonsPage/>
            </stores.Spendings.Context.Provider>
          </stores.Config.Context.Provider>,
          root
        );
      });
      await flush();
    };

    test(`without a card, asks for a payment method and shows the tiers locked`, async () => {
      await renderWith(planWithFlags([`not_charged`]), true);

      expect(root.textContent).to.contain(`Add a payment method to buy an add-on.`);
      expect(root.querySelector(`a[href="https://payments.example/add"]`)).to.exist;

      const basic = Array.from(root.querySelectorAll(`label`))
        .find((l) => l.textContent.includes(`Basic`))
        .querySelector(`input`);
      expect(basic.disabled).to.equal(true);
      expect(root.textContent).to.contain(`$50.00/mo`);
      expect(root.textContent).not.to.contain(`Contact support to switch`);
    });

    test(`without a card, tells a member to ask the owner`, async () => {
      await renderWith(planWithFlags([`not_charged`]), false);

      expect(root.textContent).to.contain(`Add a payment method to buy an add-on.`);
      expect(root.textContent).to.contain(`Contact your organization owner to add a payment method.`);
      expect(root.querySelector(`a[href="https://payments.example/add"]`)).to.not.exist;
    });

    test(`with a card, shows no payment-method note`, async () => {
      await renderWith(planWithFlags([]), true);

      expect(root.textContent).not.to.contain(`Add a payment method`);
    });
  });
});
