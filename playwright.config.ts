import { defineConfig, devices } from '@playwright/test';

// PLAYWRIGHT_PORT lets parallel worktrees run the suite side by side (the preview uses --strictPort).
const PORT = Number(process.env.PLAYWRIGHT_PORT ?? 4173);
const BASE = `http://localhost:${PORT}${(process.env.VITE_BASE_PATH ?? '/').replace(/\/?$/, '/')}`;

export default defineConfig({
  testDir: './e2e',
  timeout: 240_000,
  expect: { timeout: 60_000 },
  retries: 0,
  reporter: [['list']],
  use: {
    baseURL: BASE,
    trace: 'retain-on-failure',
    // iPhone portrait viewport; Chromium engine because only its binaries are installed here.
    ...devices['iPhone 13'],
    browserName: 'chromium',
    // PLAYWRIGHT_CHANNEL=chrome runs the tests in an installed Google Chrome (headless, a temporary profile), for a
    // machine without Playwright's own Chromium download.
    ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
    // A phone set to dark: the app follows the phone's light/dark setting until a choice is made (DECISIONS.md #145),
    // and most tests were written against the dark theme. The theme test sets light itself.
    colorScheme: 'dark',
    permissions: ['microphone'],
    defaultBrowserType: 'chromium',
    launchOptions: {
      // Fake microphone so the Listening state is testable without a device. It plays BirdNET's sample redpoll on a
      // loop, so listening finds a bird (the app's own "Try the sample clip" is gone, DECISIONS.md #117).
      args: ['--autoplay-policy=no-user-gesture-required', '--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
    },
  },
  webServer: {
    command: `npm run preview -- --port ${PORT} --strictPort`,
    url: BASE,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
});
