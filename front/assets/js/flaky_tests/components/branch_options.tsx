import { useState } from "preact/hooks";
import { Option } from "./filter_menus";

export const BranchOptions = ({ branches, branch, onPick }: { branches: string[], branch: string, onPick: (branch: string) => void, }) => {
  const [search, setSearch] = useState(``);
  const found = branches.filter((name) => name.toLowerCase().includes(search.trim().toLowerCase())).sort();

  return (
    <>
      {branches.length > 8 &&
        <input type="text" className="form-control w-100 mb2" aria-label="Search branches" placeholder="Search branches" value={search}
          onInput={(e) => setSearch(e.currentTarget.value)}/>}
      <div className="flaky-options">
        {!search.trim() && <Option selected={!branch} onClick={() => onPick(``)}>All branches</Option>}
        {found.map((name) => <Option key={name} selected={name === branch} onClick={() => onPick(name)}>{name}</Option>)}
        {found.length === 0 && <p className="gray ma0 pa2">No branch with this name.</p>}
      </div>
    </>
  );
};
