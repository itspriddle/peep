export const repository = "https://github.com/itspriddle/peep";

// Repository files the site publishes as pages (src/content.config.ts), keyed by path from the
// repository root. A link to one of them goes to the page instead of GitHub.
export const publishedDocs: Readonly<Record<string, string>> = {
    "docs/THEMES.md": "/themes",
    "docs/REX.md": "/rex",
};
