/**
 * What happens to the sound between the microphone and a bird's name, in words, for the help page (DECISIONS.md #109).
 * The iPhone's Help has the same words (`Help.steps`, checked through scripts/export-ios-fixtures.mts). Listen no longer
 * shows the steps (#251).
 */
export const PIPELINE_STEPS: ReadonlyArray<{ title: string; text: string }> = [
  { title: 'Microphone', text: 'The mic captures sound; it stays on your phone.' },
  { title: 'Resample', text: 'Converted to mono at 48 kHz (BirdNET+ V3.0 then works at 32 kHz).' },
  { title: 'Window', text: 'Cut into overlapping 3 s windows so no call falls between them.' },
  { title: 'Spectrogram', text: 'Each window becomes two pictures of pitch over time (0–3 kHz, 0.5–15 kHz).' },
  { title: 'Neural network', text: 'A neural network scores every class it knows (11,725 in BirdNET+ V3.0, 6,522 in V2.4); several can score high.' },
  { title: 'Location & season', text: 'A second model drops species not expected here this week.' },
  { title: 'Result', text: 'Anything above your minimum is shown.' },
];
