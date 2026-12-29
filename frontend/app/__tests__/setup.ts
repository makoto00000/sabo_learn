import "@testing-library/jest-dom/vitest";

// jsdom does not have this, and the router calls it when a page opens.
window.scrollTo = () => {};
