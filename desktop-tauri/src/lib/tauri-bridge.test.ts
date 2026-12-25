import { describe, expect, it } from 'vitest';

import {
  exceedsLocalCapacity,
  isTauriRuntime,
  redactForRecording,
} from './tauri-bridge';

describe('desktop-tauri bridge helpers', () => {
  it('masks developer home paths and secret keys when Recording Clean Mode is enabled', () => {
    const sample = 'Opened /Users/dev/project and C:\\Users\\dev\\repo with mc_live_secret12345678';
    expect(redactForRecording(sample, false)).toBe(sample);
    const cleaned = redactForRecording(sample, true);
    expect(cleaned).not.toContain('/Users/dev');
    expect(cleaned).not.toContain('C:\\Users\\dev');
    expect(cleaned).not.toContain('secret12345678');
    expect(cleaned).toContain('mc_live_••••••••');
  });

  it('detects when a model exceeds safe local VRAM / RAM capacity', () => {
    expect(exceedsLocalCapacity(410, 24)).toBe(true);
    expect(exceedsLocalCapacity(11, 24)).toBe(false);
    expect(isTauriRuntime()).toBe(false);
  });
});
