import { defineConfig } from '@playwright/test';

// Drives the built app itself (Electron), not a browser: `bun run e2e`
export default defineConfig({
	testDir: 'test/e2e',
	timeout: 120_000,
	workers: 1,
	fullyParallel: false,
	retries: process.env.CI ? 1 : 0,
	reporter: [['list']],
	outputDir: 'test-results',
});
