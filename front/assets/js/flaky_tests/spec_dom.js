require("../billing/spec_dom")

Object.assign(require("billboard.js"), { bar: () => "bar" })

const router = require.resolve("react-router-dom")
require(router)
require.cache[router].exports = {
  ...require(router),
  Link: ({ to, children }) => require("preact").h("a", { href: to }, children),
  useParams: () => ({ testId: location.pathname.slice(1) || "t1" }),
  useSearchParams: () => {
    const [params, setParams] = require("preact/hooks").useState(new URLSearchParams(location.search))
    return [params, (next) => setParams(new URLSearchParams(next))]
  }
}
