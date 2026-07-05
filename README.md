# Driver Monitoring System (DMS)

Real-time driver distraction and drowsiness monitoring from a webcam, with contactless heart-rate estimation (rPPG). The main loop runs in MATLAB; face landmark detection runs in Python via MediaPipe Face Mesh, called from MATLAB through a lightweight bridge.

## Features

- **Head-pose (owl) distraction detection** — nose-tip deviation and pose-triangle angles against a per-driver calibrated baseline detect the head turning away from the road.
- **Gaze (lizard) distraction detection** — iris offset relative to the eye corners detects eyes-only glances while the head stays still.
- **Microsleep / sleep detection** — Eye Aspect Ratio (EAR) below threshold for a sustained time triggers microsleep (≥ 4 s) and sleep (≥ 7 s) alarms.
- **Short/long alarm logic** — long alarms fire on continuous distraction (≥ 5 s); short alarms fire on cumulative distraction (≥ 10 s within a 30 s sliding window).
- **Remote heart rate (rPPG)** — mean RGB over an adaptive facial skin mask, FastICA + FFT (Van der Kooij & Naber method), with SNR-based outlier rejection, jump clamping and median filtering. Updated every 5 s over a 20 s buffer.
- **Live overlay** — driver state (color-coded), heart rate and SNR burned onto the video; optional landmark debug drawing; optional MP4 recording.
- **Benchmarking mode** — headless time-bound runs with per-frame, per-stage timing written to CSV and analyzed with `analyzeProfile`.

## Driver states

| State | Trigger |
|---|---|
| Focused on the road | Baseline |
| Distracted – Owl (short/long) | Head turned away (nose deviation / pose angles) |
| Distracted – Lizard (short/long) | Gaze off-road (iris offset) |
| Microsleep | Eyes closed ≥ 4 s |
| Sleep | Eyes closed ≥ 7 s |

## Architecture

```
runDMS.m  (MATLAB main loop)
   │  py.importlib
   ▼
mediapipe_bridge.py  ── webcam capture (OpenCV) + MediaPipe Face Mesh (478 landmarks, iris refined)
   │  flat landmark list back to MATLAB
   ▼
helper_functions/  ── EAR, landmark drawing, overlay, skin-mask RGB, rPPG HR estimation, profiling
rppg/libraries/    ── FastICA (used by estimateHR)
```

## Requirements

- MATLAB (with Python interoperability, `pyenv`)
- Python 3.x with the packages in [requirements.txt](requirements.txt):
  - `mediapipe==0.10.21`
  - `opencv-python==4.10.0.84`
  - `numpy==1.26.4`
- A webcam

## Setup

1. Install the Python dependencies:

   ```bash
   pip install -r requirements.txt
   ```

2. Point MATLAB to that Python interpreter (once per MATLAB session/installation):

   ```matlab
   pyenv('Version', 'C:\path\to\python.exe');
   ```

3. Make sure the project root is the working directory (the bridge module is imported by name).

## Usage

Run in MATLAB:

```matlab
runDMS
```

On start, look straight at the road/camera during the ~3 s calibration window to set the personal baseline (nose position, pose angles, iris offsets).

Keyboard controls in the preview window:

| Key | Action |
|---|---|
| `C` | Start / redo calibration |
| `D` | Toggle debug landmark drawing |
| `Q` | Quit |

### Options (edit the Parameters block at the top of [runDMS.m](runDMS.m))

- `RECORD = true` — save the annotated video to `DMS_output.mp4`.
- `HEADLESS = true` — no figure, auto-calibration, auto-stop after `HEADLESS_RUN_SEC` seconds (for benchmarking).
- `PROFILE = true` — write per-frame stage timings to `dms_timings.csv`; analyze with:

  ```matlab
  analyzeProfile('dms_timings.csv')
  ```

All detection thresholds (nose/iris/EAR thresholds, alarm durations, HR band and filtering) live in the same Parameters block.

## Project layout

| Path | Contents |
|---|---|
| [runDMS.m](runDMS.m) | Main script: parameters, calibration, state machine, display, recording |
| [mediapipe_bridge.py](mediapipe_bridge.py) | Webcam capture + Face Mesh landmark detection, called via `py.*` |
| [helper_functions/](helper_functions/) | `computeEAR`, `drawLandmarks`, `addOverlay`, `getFaceMeanRGB`, `estimateHR`, `analyzeProfile` |
| [rppg/](rppg/) | Third-party rPPG toolbox (FastICA libraries used by `estimateHR`) |
| [report.pdf](report.pdf) | Project report |

## Credits & license

Heart-rate estimation follows: van der Kooij & Naber (2019), *Standardized procedures for the testing and reporting of remote heart rate imaging*, Behavior Research Methods. The [rppg/](rppg/) directory contains the third-party rPPG/FastICA code, distributed under CC BY-NC-SA (see [rppg/LICENSE-CC-BY-NC-SA](rppg/LICENSE-CC-BY-NC-SA)).
