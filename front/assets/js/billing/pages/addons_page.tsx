import { Fragment } from "preact";
import { useContext, useEffect, useReducer } from "preact/hooks";
import * as stores from "../stores";
import * as components from "../components";
import * as types from "../types";

export const AddonsPage = () => {
  const config = useContext(stores.Config.Context);
  const spendings = useContext(stores.Spendings.Context);
  const [state, dispatch] = useReducer(stores.Addons.Reducer, stores.Addons.EmptyState);
  const plan = spendings.state.currentSpending?.plan;
  const needsPaymentMethod = config.isBasicPlan && plan && !plan.withPaymentDetails();

  const fetchGroups = () => {
    if (!config.addonsUrl) return;

    const url = new URL(config.addonsUrl, location.origin);

    dispatch({ type: `SET_STATUS`, value: stores.Addons.Status.Loading });

    fetch(url, { credentials: `same-origin` })
      .then((response) => response.json())
      .then((json) => {
        const groups = json.groups.map(
          types.Addons.AddonGroup.fromJSON
        ) as types.Addons.AddonGroup[];

        dispatch({ type: `SET_GROUPS`, groups });
        dispatch({ type: `SET_STATUS`, value: stores.Addons.Status.Loaded });
      })
      .catch(() => {
        dispatch({ type: `SET_STATUS`, value: stores.Addons.Status.Error });
      });
  };

  useEffect(() => {
    fetchGroups();
  }, []);

  const handleUpdate = (addonName: string, enabled: boolean) => {
    if (!config.updateAddonUrl) return;

    dispatch({ type: `SET_UPDATING`, value: addonName });
    dispatch({ type: `SET_ERROR`, value: null });

    fetch(config.updateAddonUrl, {
      method: `POST`,
      credentials: `same-origin`,
      headers: {
        "Content-Type": `application/json`,
        "x-csrf-token": getCSRFToken(),
      },
      body: JSON.stringify({ addon_name: addonName, enabled }),
    })
      .then((response) => response.json())
      .then((json) => {
        dispatch({ type: `SET_UPDATING`, value: null });
        if (json.ok) {
          fetchGroups();
        } else {
          dispatch({ type: `SET_ERROR`, value: json.error || `Failed to update add-on.` });
        }
      })
      .catch(() => {
        dispatch({ type: `SET_UPDATING`, value: null });
        dispatch({ type: `SET_ERROR`, value: `Failed to update add-on.` });
      });
  };

  return (
    <Fragment>
      <div className="mb3">
        <p className="mb0 b f3">Add-ons</p>
        <div className="gray measure">
          Manage your support and success tiers. Changes may affect your billing.
          {config.pricingUrl && (
            <Fragment>
              {` `}
              <a href={config.pricingUrl} target="_blank" rel="noreferrer" className="link b">
                See pricing details
              </a>
            </Fragment>
          )}
        </div>
      </div>

      {needsPaymentMethod && (
        <div className="bb b--black-075 br3 shadow-3 bg-white pa3 mb3">
          <div className="mb2">
            Add a payment method to buy an add-on. Until then, you can see the tiers and their prices, but not select them.
          </div>
          {config.isBillingManager && plan.hasPaymentMethodUrl() && (
            <a href={plan.paymentMethodUrl} target="_blank" rel="noreferrer" className="btn btn-primary">
              Add payment method ↗
            </a>
          )}
          {!config.isBillingManager && (
            <div className="f6 gray">Contact your organization owner to add a payment method.</div>
          )}
        </div>
      )}

      {state.status === stores.Addons.Status.Loading && (
        <components.Loader.LoadingSpinner text="Loading add-ons..."/>
      )}

      {state.status === stores.Addons.Status.Error && (
        <div className="bb b--black-075 br3 shadow-3 bg-white pa3">
          <div className="red">Failed to load add-ons.</div>
        </div>
      )}

      {state.error && (
        <div className="bb b--black-075 br3 shadow-3 bg-white pa3 mb3">
          <div className="red">{state.error}</div>
        </div>
      )}

      {state.status === stores.Addons.Status.Loaded &&
        state.groups.length > 0 && (
        <div className="flex" style={{ gap: `24px` }}>
          {state.groups.map((group) => (
            <div key={group.name} style={{ flex: `1 1 0%`, minWidth: 0 }}>
              <components.TierSelector
                key={group.name}
                group={group}
                updating={state.updating}
                onUpdate={handleUpdate}
              />
            </div>
          ))}
        </div>
      )}

      {state.status === stores.Addons.Status.Loaded &&
        state.groups.length === 0 && (
        <div className="bb b--black-075 br3 shadow-3 bg-white pa3">
          <div className="gray tc">No add-ons available.</div>
        </div>
      )}
    </Fragment>
  );
};

const getCSRFToken = (): string => {
  const meta = document.querySelector(`meta[name="csrf-token"]`);
  return meta ? (meta as HTMLMetaElement).content : ``;
};
