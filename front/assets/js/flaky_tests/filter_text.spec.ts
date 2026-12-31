import { expect } from "chai";
import { describe, test } from "mocha";
import { ignoredPart, parse, valueOf, withValue } from "./filter_text";

describe(`Filter text`, () => {
  [
    { text: ``, tokens: [] },
    { text: `@git.branch:main @date.from:now-30d`, tokens: [[`git.branch`, `main`], [`date.from`, `now-30d`]] },
    { text: `@test.name:"adds a coupon"   @metric.age:>30`, tokens: [[`test.name`, `adds a coupon`], [`metric.age`, `>30`]] },
    { text: `@label:"slow" @label:"payments"`, tokens: [[`label`, `slow`], [`label`, `payments`]] },
    { text: `@test.name:"not closed yet`, tokens: [[`test.name`, `not closed yet`]] },
    { text: `@test.name:"not closed @git.branch:main`, tokens: [[`test.name`, `not closed `], [`git.branch`, `main`]] },
    { text: `@is.resolved: true`, tokens: [[`is.resolved`, ``]] },
    { text: `checkout @git.branch:release-*`, tokens: [[`git.branch`, `release-*`]] },
    { text: `@test.group:"Orders::Checkout"`, tokens: [[`test.group`, `Orders::Checkout`]] },
  ].forEach(({ text, tokens }) => {
    test(`reads ${text || `an empty filter`}`, () => {
      expect(parse(text).map(({ key, value }) => [key, value])).to.deep.equal(tokens);
    });
  });

  [
    { name: `adds a value in front`, text: `@date.from:now-7d`, key: `git.branch`, value: `main`, result: `@git.branch:main @date.from:now-7d` },
    { name: `quotes a value when it needs it`, text: ``, key: `git.branch`, value: `release/2.4`, result: `@git.branch:"release/2.4"` },
    { name: `replaces every value of the key`, text: `@label:a @date.from:now-7d @label:"b c"`, key: `label`, value: `d`, result: `@label:d @date.from:now-7d` },
    { name: `takes a value out`, text: `@git.branch:main @date.from:now-7d`, key: `git.branch`, value: undefined, result: `@date.from:now-7d` },
    { name: `keeps the rest as it was typed`, text: `loose @test.name:"two  spaces" @x:y @git.branch:main`, key: `git.branch`, value: `dev`, result: `@git.branch:dev loose @test.name:"two  spaces" @x:y` },
    { name: `leaves an open quote at the end`, text: `@test.name:"not closed`, key: `is.resolved`, value: `false`, result: `@is.resolved:false @test.name:"not closed` },
    { name: `drops quotes from a label`, text: ``, key: `label`, value: `the "slow" ones`, result: `@label:"the slow ones"` },
  ].forEach(({ name, text, key, value, result }) => {
    test(name, () => {
      expect(withValue(text, key, value)).to.equal(result);
      expect(valueOf(result, key)).to.equal(value?.replace(/"/g, ``));
    });
  });

  [
    { value: `Orders::Checkout`, result: `@test.group:"Orders*Checkout"` },
    { value: `App\\Cart\\Total`, result: `@test.group:"App*Cart*Total"` },
    { value: `says "hi" to a@b.c`, result: `@test.group:"says *hi* to a*b.c"` },
    { value: `first line\r\n\tsecond line`, result: `@test.group:"first line*second line"` },
  ].forEach(({ value, result }) => {
    test(`puts a wildcard where the filter can't hold a character: ${JSON.stringify(value)}`, () => {
      expect(withValue(``, `test.group`, value)).to.equal(result);
    });
  });

  test(`sets several values of a key`, () => {
    expect(withValue(`@label:a @date.from:now-7d`, `label`, `b`, `c d`)).to.equal(`@label:b @label:"c d" @date.from:now-7d`);
  });

  test(`tells which part the list ignores`, () => {
    expect(ignoredPart(`checkout @git.branch:main @test.class.name:Cart`)).to.equal(`checkout @test.class.name:Cart`);
    expect(ignoredPart(`@git.branch:main @label:"a b"`)).to.equal(``);
  });
});
