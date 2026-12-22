import { expect } from "chai";
import { after, before, describe, test } from "mocha";
import { Worker as ElkWorker } from "elkjs/lib/elk-worker.min.js";

import { ApiPromotionEvent, Block, Pipeline, Promotion, Workflow } from "./model";
import { GROUP, GROUP_ROWS, MIN_OPEN_W, MapLayout, groupLabel, initLayout, layoutMap, promotionLabel } from "./layout";

const CLOSED = { w: 300, h: 72 };
const SIZE = { w: 240, h: 80 };

const workflowWith = (names: string[], chain: boolean, after = false) => {
  const pipeline = { id: `p`, name: `Build`, parent: null, blocks: [], promotions: [] } as unknown as Pipeline;
  names.forEach((name, i) => {
    const deps = chain && i > 0 ? [pipeline.blocks[i - 1]] : [];
    pipeline.blocks.push({ id: name, name, deps, jobs: [], pipeline } as Block);
  });
  if (after) pipeline.blocks.push({ id: `after`, name: `After pipeline`, deps: [], jobs: [], pipeline, after: true } as Block);
  return { pipelines: [pipeline] } as unknown as Workflow;
};

const workflowOf = (blocks: [string, string[]][]) => {
  const pipeline = { id: `p`, name: `Build`, parent: null, blocks: [], promotions: [] } as unknown as Pipeline;
  for (const [name, deps] of blocks) {
    pipeline.blocks.push({ id: name, name, deps: deps.map((d) => pipeline.blocks.find((b) => b.name === d)), jobs: [], pipeline } as Block);
  }
  return { pipelines: [pipeline] } as unknown as Workflow;
};

const promoted = (runs: number) => {
  const root = { id: `ci`, name: `Build`, parent: null, blocks: [], promotions: [] } as unknown as Pipeline;
  const kids = Array.from({ length: runs }, (_, i) => ({ id: `run${i + 1}`, name: `Deploy`, parent: root, children: [], blocks: [], promotions: [], trigger: `PROMOTION`, parameters: [], attempt: i + 1 }) as unknown as Pipeline);
  root.promotions = [{ name: `Deploy`, pipelines: kids, events: kids.map((k) => ({ pipeline_id: k.id, auto: false, author: `Ana` })) } as unknown as Promotion];
  return { pipelines: [root, ...kids] } as unknown as Workflow;
};

const layout = (wf: Workflow, open: boolean) => layoutMap(wf, () => open, () => SIZE, CLOSED);

const grown = (wf: Workflow, name: string | null, dw: number, dh: number) =>
  layoutMap(wf, () => true, (b) => (b.name === name ? { w: SIZE.w + dw, h: SIZE.h + dh } : SIZE), CLOSED);

const moves = (before: MapLayout, after: MapLayout) =>
  Object.fromEntries([...before.blocks].map(([id, b]) => [id, [after.blocks.get(id).x - b.x, after.blocks.get(id).y - b.y]]));

describe(`layoutMap`, () => {
  const realWorker = globalThis.Worker;

  before(() => {
    globalThis.Worker = class extends ElkWorker {
      addEventListener = () => undefined;
      terminate = () => undefined;
    } as unknown as typeof Worker;
    initLayout(``, () => undefined);
  });

  after(() => {
    globalThis.Worker = realWorker;
  });

  test(`opens a one-block pipeline wide enough for its header actions`, async () => {
    const L = await layout(workflowWith([`build`], false), true);
    expect(L.pipelines.get(`p`).w).to.equal(MIN_OPEN_W);
  });

  test(`opens blocks without dependencies in one column at the minimum width`, async () => {
    const L = await layout(workflowWith([`lint`, `test`, `docs`], false), true);
    expect(L.pipelines.get(`p`).w).to.equal(MIN_OPEN_W);
  });

  test(`keeps a wider pipeline at its own width`, async () => {
    const L = await layout(workflowWith([`build`, `test`, `deploy`], true), true);
    expect(L.pipelines.get(`p`).w).to.be.greaterThan(MIN_OPEN_W);
  });

  test(`keeps a closed pipeline at the card size`, async () => {
    const L = await layout(workflowWith([`build`], false), false);
    expect(L.pipelines.get(`p`)).to.include({ w: CLOSED.w, h: CLOSED.h, open: false });
  });

  test(`shows only the Run tab's blocks, moved down by the tab strip, when the pipeline has an after pipeline`, async () => {
    const plain = await layout(workflowWith([`build`, `test`], true), true);
    const tabbed = await layout(workflowWith([`build`, `test`], true, true), true);
    expect(tabbed.blocks.has(`after`)).to.equal(false);
    expect(tabbed.blocks.get(`build`).y - plain.blocks.get(`build`).y).to.equal(30);
    expect(tabbed.blocks.get(`test`).x).to.equal(plain.blocks.get(`test`).x);
    expect(tabbed.pipelines.get(`p`).h - plain.pipelines.get(`p`).h).to.equal(30);
  });

  test(`shows only the after pipeline's jobs on the After tab, in a box the same size as on the Run tab`, async () => {
    const wf = workflowWith([`build`, `test`], true, true);
    const run = await layout(wf, true);
    const after = await layoutMap(wf, () => true, () => SIZE, CLOSED, () => 0, () => `after`);
    expect([...after.blocks.keys()]).to.deep.equal([`after`]);
    expect(after.blocks.get(`after`)).to.deep.equal({ ...run.blocks.get(`build`), ...SIZE });
    expect(after.pipelines.get(`p`)).to.deep.equal(run.pipelines.get(`p`));
  });

  test(`shows only the initialization job on the Init tab`, async () => {
    const wf = workflowWith([`build`], false);
    const p = wf.pipelines[0];
    p.initBlock = { id: `p/Initialization`, name: `Initialization`, deps: [], jobs: [], pipeline: p, init: true } as Block;
    const init = await layoutMap(wf, () => true, () => SIZE, CLOSED, () => 0, () => `init`);
    expect([...init.blocks.keys()]).to.deep.equal([`p/Initialization`]);
    expect(init.blocks.get(`p/Initialization`).y).to.equal((await layout(wf, true)).blocks.get(`build`).y);
  });

  test(`sizes the box for its largest tab, so switching tabs does not move the map`, async () => {
    const wf = workflowWith([`build`], false, true);
    const tall = (tab: `run` | `after`) => layoutMap(wf, () => true, (b) => (b.after ? { w: SIZE.w + 400, h: SIZE.h + 300 } : SIZE), CLOSED, () => 0, () => tab);
    const [run, after] = [await tall(`run`), await tall(`after`)];
    expect(run.pipelines.get(`p`)).to.deep.equal(after.pipelines.get(`p`));
    expect(run.pipelines.get(`p`).h - (await layout(wf, true)).pipelines.get(`p`).h).to.equal(300);
    expect(run.pipelines.get(`p`).w).to.equal(28 + SIZE.w + 400 + 28);
  });

  test(`falls back to the Run tab when the remembered tab is gone`, async () => {
    const wf = workflowWith([`build`], false);
    const L = await layoutMap(wf, () => true, () => SIZE, CLOSED, () => 0, () => `after`);
    expect([...L.blocks.keys()]).to.deep.equal([`build`]);
  });

  test(`moves the blocks down by the details band under the header`, async () => {
    const wf = workflowWith([`build`], false, true);
    const plain = await layout(wf, true);
    const detailed = await layoutMap(wf, () => true, () => SIZE, CLOSED, () => 44);
    expect(detailed.blocks.get(`build`).y - plain.blocks.get(`build`).y).to.equal(44);
    expect(detailed.pipelines.get(`p`).h - plain.pipelines.get(`p`).h).to.equal(44);
  });

  test(`opens a block without reordering: earlier blocks stay, its row's later blocks move right by its growth, later rows move down`, async () => {
    const wf = workflowOf([`a`, `b`, `c`, `d`, `e`, `f`, `g`, `h`].map((name): [string, string[]] => [name, []]));
    const before = await grown(wf, null, 0, 0);
    const after = await grown(wf, `e`, 20, 420);
    expect(moves(before, after)).to.deep.equal({ a: [0, 0], b: [0, 0], c: [0, 0], d: [0, 0], e: [0, 0], f: [20, 0], g: [0, 420], h: [0, 420] });
  });

  test(`lays out groups with dependencies in rows, routes their edges to the blocks, and opening a first-row block only moves the later rows down`, async () => {
    const wf = workflowOf([[`a1`, []], [`a2`, [`a1`]], [`a3`, [`a2`]], [`b1`, []], [`b2`, [`b1`]], [`c`, []], [`d`, []], [`f1`, []], [`f2`, [`f1`]], [`f3`, [`f1`]]]);
    const before = await grown(wf, null, 0, 0);
    const after = await grown(wf, `a2`, 20, 220);
    const p = before.pipelines.get(`p`);
    expect([...before.routes.keys()]).to.have.members([`a1->a2`, `a2->a3`, `b1->b2`, `f1->f2`, `f1->f3`]);
    for (const [id, points] of before.routes) {
      const [from, to] = id.split(`->`).map((name) => before.blocks.get(name));
      const [start, end] = [points[0], points[points.length - 1]];
      expect(start.x, id).to.equal(p.x + from.x + from.w);
      expect(start.y - p.y, id).to.be.within(from.y, from.y + from.h);
      expect(end.x, id).to.equal(p.x + to.x);
      expect(end.y - p.y, id).to.be.within(to.y, to.y + to.h);
    }
    expect(moves(before, after)).to.deep.include({ a2: [0, 0], b1: [0, 220], b2: [0, 220], c: [0, 220], d: [0, 220], f1: [0, 220], f2: [0, 220], f3: [0, 220] });
  });

  test(`places the groups in the order of the pipeline's YAML, not by size`, async () => {
    const L = await layout(workflowOf([[`f1`, []], [`f2`, [`f1`]], [`f3`, [`f1`]], [`c`, []]]), true);
    expect(L.blocks.get(`c`).y).to.be.greaterThan(L.blocks.get(`f3`).y);
  });

  const top = (rows: number) => rows * (GROUP.row + GROUP.gap);

  test(`lists the runs of a promotion that ran more than once as one-line rows of a group, with one line from the pipeline into the group`, async () => {
    const L = await layout(promoted(3), false);
    const group = L.groups.get(`group:ci:Deploy`);
    expect([group.w, group.h]).to.deep.equal([GROUP.w, top(3) + GROUP.foot]);
    expect([`run1`, `run2`, `run3`].filter((id) => L.pipelines.has(id))).to.deep.equal([]);
    expect([...L.routes.keys()]).to.deep.equal([`ci=>group:ci:Deploy`]);
    expect(L.routes.get(`ci=>group:ci:Deploy`).at(-1)).to.deep.equal({ x: group.x, y: group.y + GROUP.row / 2 });
  });

  test(`shows the newest runs of a group up to a limit, plus any run that is open or has a line going out of it`, async () => {
    const wf = promoted(GROUP_ROWS + 3);
    const id = `group:ci:Deploy`;
    const closed = await layout(wf, false);
    expect(closed.groups.get(id).h).to.equal(top(GROUP_ROWS) + GROUP.foot);

    const last = wf.pipelines.at(-1);
    const open = await layoutMap(wf, (p) => p === last, () => SIZE, CLOSED);
    const group = open.groups.get(id);
    expect(group.h).to.equal(top(GROUP_ROWS + 1) + GROUP.foot);
    expect(open.routes.get(`${id}=>${last.id}`)[0]).to.deep.equal({ x: group.x + group.w, y: group.y + top(GROUP_ROWS) + GROUP.row / 2 });

    const parent = wf.pipelines.at(-2);
    const rerun = { id: `rerun`, name: `Deploy`, parent, children: [], blocks: [], promotions: [], trigger: `PIPELINE_PARTIAL_RERUN`, attempt: 1 } as unknown as Pipeline;
    wf.pipelines.push(rerun);
    parent.children.push(rerun);
    const withRerun = await layout(wf, false);
    const g2 = withRerun.groups.get(id);
    expect(g2.h).to.equal(top(GROUP_ROWS + 1) + GROUP.foot);
    expect(withRerun.routes.get(`${parent.id}=>rerun`)[0]).to.deep.equal({ x: g2.x + g2.w, y: g2.y + top(GROUP_ROWS) + GROUP.row / 2 });
  });

  test(`makes a run's row one line taller per parameter, up to three, and starts each run's line at its own row`, async () => {
    const wf = promoted(5);
    const give = (i: number, n: number) => (wf.pipelines[i].parameters = Array.from({ length: n }, (_, k) => ({ name: `P${k}`, value: `x` })));
    give(2, 1);
    give(3, 3);
    give(4, 7);
    wf.pipelines[5].parameters = [{ name: `REGION`, value: `` }];
    const L = await layoutMap(wf, (p) => p.id !== `ci`, () => SIZE, CLOSED);
    const group = L.groups.get(`group:ci:Deploy`);
    const down = (i: number) => L.routes.get(`group:ci:Deploy=>${wf.pipelines[i].id}`)[0].y - group.y;
    expect([1, 2, 3, 4, 5].map(down)).to.deep.equal([14, 48, 101, 188, 275]);
    expect(group.h).to.equal(323);
  });

  test(`keeps a promotion that ran once as a plain card on its own line`, async () => {
    const L = await layout(promoted(1), false);
    expect(L.groups.size).to.equal(0);
    expect([...L.routes.keys()]).to.deep.equal([`ci=>run1`]);
  });

  test(`places an open run of a group on its own to the right of the group, linked from its row`, async () => {
    const L = await layoutMap(promoted(3), (p) => p.id === `run2`, () => SIZE, CLOSED);
    const group = L.groups.get(`group:ci:Deploy`);
    const run = L.pipelines.get(`run2`);
    expect([group.w, group.h]).to.deep.equal([GROUP.w, top(3) + GROUP.foot]);
    expect(run.x).to.be.greaterThan(group.x + group.w);
    expect([`run1`, `run3`].filter((id) => L.pipelines.has(id))).to.deep.equal([]);
    expect(L.routes.get(`group:ci:Deploy=>run2`)[0]).to.deep.equal({ x: group.x + group.w, y: group.y + top(1) + GROUP.row / 2 });
    expect(L.routes.get(`group:ci:Deploy=>run2`).at(-1).x).to.equal(run.x);
  });

  test(`starts the line out of a closed run at its row on the group's right edge, and out of an open run at the run`, async () => {
    const wf = promoted(2);
    const run1 = wf.pipelines[1];
    const rerun = { id: `rerun`, name: `Deploy`, parent: run1, children: [], blocks: [], promotions: [], trigger: `PIPELINE_PARTIAL_RERUN`, attempt: 1 } as unknown as Pipeline;
    wf.pipelines.push(rerun);
    run1.children.push(rerun);
    const closed = await layout(wf, false);
    const group = closed.groups.get(`group:ci:Deploy`);
    expect(closed.routes.get(`run1=>rerun`)[0]).to.deep.equal({ x: group.x + group.w, y: group.y + GROUP.row / 2 });
    expect(closed.pipelines.get(`rerun`).x).to.be.greaterThan(group.x + group.w);

    const open = await layoutMap(wf, (p) => p.id === `run1`, () => SIZE, CLOSED);
    const box = open.pipelines.get(`run1`);
    expect(open.routes.get(`run1=>rerun`)[0]).to.deep.equal({ x: box.x + box.w, y: box.y + CLOSED.h / 2 });
  });
});

describe(`promotion line tags`, () => {
  const event = (over: Partial<ApiPromotionEvent>) => ({ pipeline_id: `run`, processed: true, result: `PASSED`, auto: false, triggered_at: 1, author: `Ana Novak`, ...over }) as ApiPromotionEvent;
  const promotion = (events: ApiPromotionEvent[], runs = [`Deploy`, `deploy`]) => ({ name: `Deploy`, events, pipelines: runs.map((name) => ({ name })) }) as unknown as Promotion;

  test(`tag a frame once for all its runs: automatic, one person, or how many people`, () => {
    expect(groupLabel(promotion([event({ auto: true, author: null }), event({ auto: true, author: null })]))).to.equal(`auto-promoted`);
    expect(groupLabel(promotion([event({}), event({}), event({ auto: true, author: null })]))).to.equal(`by Ana Novak`);
    expect(groupLabel(promotion([event({}), event({ author: `Luka Horvat` })]))).to.equal(`by 2 people`);
    expect(groupLabel(promotion([event({ author: null })]))).to.equal(`by someone`);
  });

  test(`tag a frame with the promotion's name first when a run's pipeline is named differently`, () => {
    expect(groupLabel(promotion([event({}), event({})], [`deploy.yml`, `deploy.yml`]))).to.equal(`Deploy · by Ana Novak`);
    expect(groupLabel(promotion([event({ auto: true, author: null })], [`Deploy`, `Deploy api`]))).to.equal(`Deploy · auto-promoted`);
  });

  test(`tag a single run as auto-promoted or with who promoted it, after a promotion name that differs from the pipeline's`, () => {
    const root = { id: `ci`, name: `Build` } as unknown as Pipeline;
    const run = (name: string, e: ApiPromotionEvent) => {
      const p = { id: `run`, name, parent: root, trigger: `PROMOTION` } as unknown as Pipeline;
      root.promotions = [{ name: `Deploy`, events: [e], pipelines: [p] } as unknown as Promotion];
      return p;
    };
    expect(promotionLabel(run(`Deploy`, event({ auto: true, author: null })))).to.equal(`auto-promoted`);
    expect(promotionLabel(run(`Deploy`, event({})))).to.equal(`by Ana Novak`);
    expect(promotionLabel(run(`deploy.yml`, event({})))).to.equal(`Deploy · by Ana Novak`);
  });
});

