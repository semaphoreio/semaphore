const tokenPattern = /@([\w.]+):("[^"]*"|"[^"@]*|[^\s"@]*)\s*/g;

export const DefaultText = `@is.resolved:false @date.from:now-30d`;

export const Names: Record<string, string> = {
  "is.resolved": `Resolved`,
  "date.from": `From`,
  "date.to": `Until`,
  "git.branch": `Branch`,
  "label": `Label`,
  "test.name": `Name`,
  "test.group": `Group`,
  "test.file": `File`,
  "test.suite": `Suite`,
  "test.runner": `Runner`,
  "git.commit_sha": `Commit`,
  "metric.age": `Age in days`,
  "metric.pass_rate": `Pass rate`,
  "metric.disruptions": `Failures`,
  "is.scheduled": `Has a ticket`,
};

export interface Token {
  key: string;
  value: string;
}

export const parse = (text: string): Token[] =>
  [...text.matchAll(tokenPattern)].map(([, key, value]) => ({ key, value: value.replace(/"/g, ``) }));

export const valueOf = (text: string, key: string): string | undefined =>
  parse(text).find((token) => token.key === key)?.value;

export const withValue = (text: string, key: string, ...values: string[]): string => {
  const others = text.replace(tokenPattern, (token, tokenKey) => tokenKey === key ? `` : token).trim();
  const added = values.filter(Boolean).map((value) => {
    const plain = /^(test\.|git\.branch)/.test(key) ? value.replace(/[":@\\\t\r\n]+/g, `*`) : value.replace(/"/g, ``);
    return `@${key}:${/^[\w.<>=!-]+$/.test(plain) ? plain : `"${plain}"`}`;
  });
  return [...added, others].join(` `).trim();
};

export const isSearchable = (label: string): boolean => !/[":@',]/.test(label);

export const ignoredPart = (text: string): string =>
  text.replace(tokenPattern, (token, key) => key in Names ? `` : token).trim();
