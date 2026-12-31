const imageRules = [
  { name: `Ubuntu`, pattern: /^ubuntu(\d{2})(\d{2})$/, replacement: `$1.$2` },
  { name: `Xcode`, pattern: /^(?:macos-)?xcode(\d.*)$/, replacement: `$1` },
];

export function formatOsImagesForDisplay(images: string[]): string {
  if (images.length === 0) return ``;

  const sorted = [...images].sort();
  const rule = imageRules.find(({ pattern }) => sorted.every(image => pattern.test(image)));
  const versions = rule ? sorted.map(image => image.replace(rule.pattern, rule.replacement)) : sorted;

  const label = versions.join(` or `);
  return rule ? `${rule.name} ${label}` : label;
}
