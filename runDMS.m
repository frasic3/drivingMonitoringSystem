%% 
clc; close all;
addpath("helper_functions");
%% Paths
root_dir = fileparts(mfilename('fullpath'));
lib_dir = fullfile(root_dir, 'rppg', 'libraries');
addpath(root_dir);
addpath(lib_dir);

%% Parameters
CALIB_SEC = 3; % seconds to look forward for baseline calibration
NOSE_THRESH = 0.100; % normalised deviation (x) triggering head-away detection
NOSE_DY_DOWN = 0.080; % nose_dy > this (looking down) = head-away
NOSE_DY_UP = -0.090; % nose_dy < this (looking up) = head-away
OOR_THRESH_X = 0.260; % |nose_dx| > this = face out of region of interest
OOR_THRESH_DY_D = 0.220; % nose_dy > this = face out of ROI (far down)
OOR_THRESH_DY_U = -0.280; % nose_dy < this = face out of ROI (far up)
POSE_ANGLE_DEV_MIN = [-20.0 -13.0 -20.0]; % deg: [eyeR nose eyeL] lower bound for (angle - baseline)
POSE_ANGLE_DEV_MAX = [ +7.0 +35.0  +7.0]; % deg: [eyeR nose eyeL] upper bound for (angle - baseline)
IRIS_THRESH_X = 0.008; % normalised iris x-offset for lizard distraction
IRIS_THRESH_Y = 0.005; % normalised iris y-offset for lizard distraction
EAR_THRESH = 0.300; % Eye Aspect Ratio below this = eyes closed
LONG_OWL_SEC = 5.0;   % continuous head-away time for long owl alarm
SHORT_OWL_WIN = 30.0;  % sliding-window length for short owl [s]
SHORT_OWL_CUM = 10.0;  % cumulative away time inside window [s]
SHORT_OWL_RESET = 2.0;   % focused time needed to clear short owl alarm [s]
MICROSLEEP_SEC = 4.0;   % eye-closure threshold for microsleep
SLEEP_SEC = 7.0;   % eye-closure threshold for sleep
EYE_RESET_SEC = 2.0;   % eye-open time to clear microsleep/sleep alarm
RPPG_BUF_SEC = 20;    % seconds of RGB history for rPPG
RPPG_UPDATE_SEC = 5;   % update heart rate every N seconds
BPM_RANGE = [45 165];
HR_SNR_MIN   = 0;     % dB; estimates with lower SNR are rejected as outliers
HR_MAX_JUMP  = 8;     % BPM; clamp |new - displayed| per update
HR_MEDIAN_N  = 5;     % median-filter window over recent accepted estimates
RECORD = false; % set false to skip MP4 saving (live preview only)
OUT_FILE = fullfile(root_dir, 'DMS_output.mp4');

% --- Benchmarking flags ---
HEADLESS         = false;  % true: no figure/imshow, auto calibration, time-bound run
HEADLESS_RUN_SEC = 60;     % auto-stop duration in HEADLESS mode [s]
PROFILE          = false;  % true: per-frame timing CSV at PROFILE_CSV
PROFILE_CSV      = fullfile(root_dir, 'dms_timings.csv');

%% Landmark index maps  
% Right eye EAR: p1 outer, p2 up-out, p3 up-in, p4 inner, p5 lo-in, p6 lo-out
RE_IDX = [33 160 158 133 153 144] + 1;
% Left eye EAR
LE_IDX = [263 387 385 362 373 380] + 1;
% Nose tip (used for head direction)
NOSE_IDX  = 4 + 1;       % landmark 4
% Right iris centre, left iris centre
R_IRIS_IDX = 468 + 1;
L_IRIS_IDX = 473 + 1;
% Eye corners for iris offset reference
R_EYE_OUT  = 33  + 1;  R_EYE_IN = 133 + 1;
L_EYE_OUT  = 263 + 1;  L_EYE_IN = 362 + 1;
% Pose-triangle: outer eye corners + nose tip (apex at nose)
% Vertex order: right eye outer (33), nose tip (4), left eye outer (263)
POSE_TRI_IDX = [33 4 263] + 1;

%% Initialise Python bridge 
fprintf('Initialising Python MediaPipe bridge...\n');
try
    bridge = py.importlib.import_module('mediapipe_bridge');
    ok = bridge.initialize(0);
    if ~ok; error('Cannot open webcam in Python.'); end
catch ME
    error(['Python bridge failed: ' ME.message ...
           '\nCheck pyenv and that mediapipe/cv2 are installed.']);
end

%% Video writer
if RECORD
    if isfile(OUT_FILE)
        try
            delete(OUT_FILE);
        catch
            [p, n, e] = fileparts(OUT_FILE);
            OUT_FILE = fullfile(p, sprintf('%s_%s%s', n, char(datetime('now','Format','yyyyMMdd_HHmmss')), e));
            warning('DMS_output.mp4 locked, writing to %s instead.', OUT_FILE);
        end
    end
    vw = VideoWriter(OUT_FILE, 'MPEG-4');
    vw.FrameRate = 20;
    open(vw);
end

%% Display figure (skipped in HEADLESS mode)
hFig = []; hAx = []; hAxOv = []; hNoFaceTxt = []; hOORTxt = []; hImg = [];
if ~HEADLESS
    hFig = figure('Name','DMS - C: (re)calibrate  D: toggle debug  Q: quit','NumberTitle','off', ...
                  'KeyPressFcn', @handleKey);
    setappdata(hFig,'stop',false);
    setappdata(hFig,'start_calib',false);
    setappdata(hFig,'recalibrate',false);
    setappdata(hFig,'debug_on',false);
    hAx = axes('Parent', hFig, 'Position', [0 0 1 1], ...
               'Visible', 'off', 'XTick', [], 'YTick', []);
    hAxOv = axes('Parent', hFig, 'Position', [0 0 1 1], ...
                 'Color', 'none', 'XLim', [0 1], 'YLim', [0 1], ...
                 'Visible', 'off', 'HitTest', 'off', 'PickableParts', 'none');
    uistack(hAxOv, 'top');
    hNoFaceTxt = text(0.5, 0.5, 'No face detected', 'Parent', hAxOv, ...
        'Units', 'data', 'HorizontalAlignment', 'center', ...
        'VerticalAlignment', 'middle', 'FontSize', 20, 'FontWeight', 'bold', ...
        'Color', 'white', 'BackgroundColor', 'r', 'Visible', 'off');
    hOORTxt = text(0.5, 0.5, 'Out of region of interest', 'Parent', hAxOv, ...
        'Units', 'data', 'HorizontalAlignment', 'center', ...
        'VerticalAlignment', 'middle', 'FontSize', 20, 'FontWeight', 'bold', ...
        'Color', 'white', 'BackgroundColor', 'k', 'Visible', 'off');
end

%% Wait for user to start calibration (skipped in HEADLESS: auto-calibrate immediately)
if ~HEADLESS
    fprintf('Press C in the figure window to start the calibration.\n');
    while ~getappdata(hFig,'start_calib') && ~getappdata(hFig,'stop')
        [frame, ~, w, ~] = getFrameAndLM(bridge);
        if ~isempty(frame)
            frame = insertText(frame, [w/2, 30], 'Press C to start the calibration', ...
                'FontSize',18,'BoxColor',[0 0 0],'BoxOpacity',0.7,'TextColor','white', ...
                'AnchorPoint','CenterTop');
            frame = insertText(frame, [w/2, 65], 'D: toggle debug   Q: quit', ...
                'FontSize',14,'BoxColor',[0 0 0],'BoxOpacity',0.6,'TextColor','white', ...
                'AnchorPoint','CenterTop');
            hImg = showFrame(hImg, frame, hAx);
        end
        drawnow limitrate;
    end
    if getappdata(hFig,'stop')
        bridge.release();
        if RECORD; close(vw); end
        try close(hFig); catch; end
        return;
    end
end

%% Calibration phase (single call; same path used by C-key re-calibration)
[nose_cx, nose_cy, pose_angles0, hImg] = doCalibration( ...
    bridge, hAx, hImg, CALIB_SEC, NOSE_IDX, POSE_TRI_IDX);
% Clear recalibrate flag: initial C press sets both start_calib and
% recalibrate, otherwise main loop would run calibration a second time.
if ~HEADLESS; setappdata(hFig,'recalibrate',false); end

%% State variables

% Owl
head_away_start = NaN;    
long_alarm = false;
short_log = zeros(0,2);
short_alarm = false;
short_focus_start = NaN;  

% Lizard 
lizard_away_start = NaN;
lizard_alarm_long = false;
lizard_short_log = zeros(0,2);
lizard_alarm_short= false;
lizard_focus_start= NaN;

% Eyes 
eye_close_start = NaN;    
eye_open_start = NaN;     
eye_alarm = 0;       

% rPPG
rgb_buf = zeros(0,3);
t_buf = zeros(0,1);
hr_bpm = NaN;
snr_db = NaN;
t_last_hr = -Inf;
hr_raw_buf = zeros(0,1);   % recent accepted (post-gate) raw estimates
hr_display = NaN;          % smoothed value shown on overlay

state = 'Focused on the road';
t_start = tic;

%% Profile buffers (active only when PROFILE=true)
if PROFILE
    PROF_PREALLOC = 20000;
    prof_n        = 0;
    prof_idx      = zeros(PROF_PREALLOC,1);
    prof_t_now    = zeros(PROF_PREALLOC,1);
    prof_capture  = zeros(PROF_PREALLOC,1);
    prof_compute  = zeros(PROF_PREALLOC,1);
    prof_rppg     = zeros(PROF_PREALLOC,1);
    prof_hr       = zeros(PROF_PREALLOC,1);
    prof_draw     = zeros(PROF_PREALLOC,1);
    prof_total    = zeros(PROF_PREALLOC,1);
    prof_face     = false(PROF_PREALLOC,1);
end

%% Main Loop
if HEADLESS
    fprintf('DMS running headless for %.0f s (PROFILE=%d).\n', HEADLESS_RUN_SEC, PROFILE);
else
    fprintf('DMS running. Keys: C re-calibrate, D toggle debug, Q quit.\n');
end

while true
    %% Stop conditions
    if HEADLESS
        if toc(t_start) >= HEADLESS_RUN_SEC; break; end
    else
        if getappdata(hFig,'stop'); break; end
        %% Re-calibration request (C key)
        if getappdata(hFig,'recalibrate')
            setappdata(hFig,'recalibrate',false);
            [nose_cx, nose_cy, pose_angles0, hImg] = doCalibration( ...
                bridge, hAx, hImg, CALIB_SEC, NOSE_IDX, POSE_TRI_IDX);
            head_away_start = NaN; long_alarm = false;
            short_log = zeros(0,2); short_alarm = false; short_focus_start = NaN;
            lizard_away_start = NaN; lizard_alarm_long = false;
            lizard_short_log = zeros(0,2); lizard_alarm_short = false; lizard_focus_start = NaN;
            eye_close_start = NaN; eye_open_start = NaN; eye_alarm = 0;
            hr_raw_buf = zeros(0,1); hr_display = NaN;
            hr_bpm = NaN; snr_db = NaN; t_last_hr = -Inf;
            state = 'Focused on the road';
            t_start = tic;
        end
    end

    iter_t0 = tic;
    t_now = toc(t_start);

    %% Get frame and landmarks
    cap_t0 = tic;
    [frame, h, w, lm] = getFrameAndLM(bridge);
    t_capture = toc(cap_t0);
    if isempty(frame); continue; end

    %% Face not detected
    if isempty(lm)
        if ~HEADLESS
            out = drawROILines(frame, nose_cx, nose_cy, OOR_THRESH_X, OOR_THRESH_DY_D, OOR_THRESH_DY_U);
            if RECORD; writeVideo(vw, out); end
            hImg = showFrame(hImg, out, hAx);
            set(hNoFaceTxt, 'Visible', 'on');
            set(hOORTxt,    'Visible', 'off');
            drawnow limitrate;
        end

        % Tracking is invalid: reset state-machine accumulators so that
        % long/short alarms do not latch across time gaps.
        head_away_start = NaN;
        long_alarm = false;
        short_log = zeros(0,2);
        short_alarm = false;
        short_focus_start = NaN;

        lizard_away_start = NaN;
        lizard_alarm_long = false;
        lizard_short_log = zeros(0,2);
        lizard_alarm_short= false;
        lizard_focus_start= NaN;

        eye_close_start = NaN;
        eye_open_start  = NaN;
        eye_alarm = 0;

        if PROFILE
            prof_n = prof_n + 1;
            prof_idx(prof_n)     = prof_n;
            prof_t_now(prof_n)   = t_now;
            prof_capture(prof_n) = t_capture;
            prof_total(prof_n)   = toc(iter_t0);
            prof_face(prof_n)    = false;
        end
        continue;
    end
    if ~HEADLESS; set(hNoFaceTxt, 'Visible', 'off'); end

    %% Out of region of interest
    % If nose tip strays far beyond the owl-distraction range the face is
    % considered to have left the camera's monitoring region. Render two
    % black vertical bars on the image sides and an "Out of region of
    % interest" label, then skip the rest of the pipeline for this frame
    % (state machines and rPPG accumulation are paused).
    nose_x_oor = lm(NOSE_IDX, 1);
    nose_y_oor = lm(NOSE_IDX, 2);
    nose_dx_oor = nose_x_oor - nose_cx;
    nose_dy_oor = nose_y_oor - nose_cy;
    if abs(nose_dx_oor) > OOR_THRESH_X || ...
       nose_dy_oor > OOR_THRESH_DY_D || nose_dy_oor < OOR_THRESH_DY_U
        if ~HEADLESS
            out = drawROILines(frame, nose_cx, nose_cy, OOR_THRESH_X, OOR_THRESH_DY_D, OOR_THRESH_DY_U);
            if RECORD; writeVideo(vw, out); end
            hImg = showFrame(hImg, out, hAx);
            set(hOORTxt, 'Visible', 'on');
            drawnow limitrate;
        end

        % Face detected but outside monitoring ROI: reset state-machine
        % accumulators so alarms do not latch while out-of-ROI.
        head_away_start = NaN;
        long_alarm = false;
        short_log = zeros(0,2);
        short_alarm = false;
        short_focus_start = NaN;

        lizard_away_start = NaN;
        lizard_alarm_long = false;
        lizard_short_log = zeros(0,2);
        lizard_alarm_short= false;
        lizard_focus_start= NaN;

        eye_close_start = NaN;
        eye_open_start  = NaN;
        eye_alarm       = 0;

        if PROFILE
            prof_n = prof_n + 1;
            prof_idx(prof_n)     = prof_n;
            prof_t_now(prof_n)   = t_now;
            prof_capture(prof_n) = t_capture;
            prof_total(prof_n)   = toc(iter_t0);
            prof_face(prof_n)    = true;
        end
        continue;
    end
    if ~HEADLESS; set(hOORTxt, 'Visible', 'off'); end

    %% Accumulate rPPG signal
    rppg_t0 = tic;
    mean_rgb = getFaceMeanRGB(frame, lm);
    if ~any(isnan(mean_rgb))
        rgb_buf(end+1,:) = mean_rgb;
        t_buf(end+1)     = t_now;
        % Keep only last RPPG_BUF_SEC
        keep = t_buf >= t_now - RPPG_BUF_SEC;
        rgb_buf = rgb_buf(keep,:);
        t_buf = t_buf(keep);
    end
    t_rppg = toc(rppg_t0);

    %% Update heart rate
    t_hr = 0;
    if (t_now - t_last_hr) >= RPPG_UPDATE_SEC && size(rgb_buf,1) >= 60
        hr_t0 = tic;
        [hr_raw, snr_db] = estimateHR(rgb_buf, t_buf, BPM_RANGE);
        t_last_hr = t_now;
        t_hr = toc(hr_t0);

        % Outlier guard: drop low-SNR samples, clamp per-update jump vs
        % displayed value, then median-filter recent accepted estimates.
        if ~isnan(hr_raw) && ~isnan(snr_db) && snr_db >= HR_SNR_MIN
            if ~isnan(hr_display)
                d = hr_raw - hr_display;
                if abs(d) > HR_MAX_JUMP
                    hr_raw = hr_display + sign(d) * HR_MAX_JUMP;
                end
            end
            hr_raw_buf(end+1,1) = hr_raw; %#ok<SAGROW>
            if numel(hr_raw_buf) > HR_MEDIAN_N
                hr_raw_buf = hr_raw_buf(end-HR_MEDIAN_N+1:end);
            end
            hr_display = median(hr_raw_buf);
        end
        hr_bpm = hr_display;
    end

    %% Compute (EAR + iris + state machines)
    cmp_t0 = tic;
    %% Eye Aspect Ratio
    re = lm(RE_IDX, 1:2) .* [w h];
    le = lm(LE_IDX, 1:2) .* [w h];
    ear_r = computeEAR(re);
    ear_l = computeEAR(le);
    ear = (ear_r + ear_l) / 2;
    eyes_closed = ear < EAR_THRESH;

    % Eye alarm state machine
    if eyes_closed
        if isnan(eye_close_start); eye_close_start = t_now; end
        eye_open_start = NaN;
        dur = t_now - eye_close_start;
        if dur >= SLEEP_SEC
            eye_alarm = 2;
        elseif dur >= MICROSLEEP_SEC
            eye_alarm = 1;
        end
    else
        eye_close_start = NaN;
        if eye_alarm > 0
            if isnan(eye_open_start); eye_open_start = t_now; end
            if (t_now - eye_open_start) >= EYE_RESET_SEC
                eye_alarm      = 0;
                eye_open_start = NaN;
            end
        else
            eye_open_start = NaN;
        end
    end

    %% Nose-tip gaze (Owl distraction)
    nose_x = lm(NOSE_IDX, 1);
    nose_y = lm(NOSE_IDX, 2);
    nose_dx = nose_x - nose_cx;
    nose_dy = nose_y - nose_cy;
    % Pose-triangle: interior angles of the (right-eye, nose-tip, left-eye)
    % triangle are invariant to image-plane translation and to uniform
    % scaling (= driver-camera distance changes), but they deform
    % asymmetrically under yaw rotation. If each angle's deviation from the
    % calibration baseline is inside its [min,max] bounds the driver is
    % still considered frontal and a nose displacement is treated as a pure
    % translation (not a head-away condition).
    pose_angles = triAngles(lm(POSE_TRI_IDX, 1:2));
    if any(isnan(pose_angles0))
        frontal_pose = false;
    else
        pose_dev = pose_angles - pose_angles0;
        frontal_pose = all(pose_dev >= POSE_ANGLE_DEV_MIN & pose_dev <= POSE_ANGLE_DEV_MAX);
    end

    % Owl detection: position out-of-baseline AND not in frontal pose.
    % Eyes-closed no longer suppresses: higher-priority states (microsleep/
    % sleep) win on the display but the owl accumulators keep running so
    % a pre-existing long/short alarm is not cleared by a blink/microsleep.
    head_away = ~frontal_pose && ...
        (abs(nose_dx) > NOSE_THRESH || nose_dy > NOSE_DY_DOWN || nose_dy < NOSE_DY_UP);

    % Long owl
    if head_away
        if isnan(head_away_start); head_away_start = t_now; end
        if (t_now - head_away_start) >= LONG_OWL_SEC
            long_alarm = true;
        end
    else
        head_away_start = NaN;
        long_alarm = false;   
    end

    % Short owl (sliding window)
    short_log(end+1,:) = [t_now, double(head_away)];
    short_log = short_log(short_log(:,1) >= t_now - SHORT_OWL_WIN, :);
    cumul_away = 0;
    if size(short_log,1) >= 2
        dt_s = diff(short_log(:,1));
        cumul_away = sum(dt_s .* short_log(1:end-1,2));
    end
    if short_alarm
        if ~head_away
            if isnan(short_focus_start); short_focus_start = t_now; end
            if (t_now - short_focus_start) >= SHORT_OWL_RESET
                short_alarm = false;
                short_focus_start = NaN;
                short_log = zeros(0,2);  % fresh window after recovery
            end
        else
            short_focus_start = NaN;
        end
    else
        if cumul_away >= SHORT_OWL_CUM
            short_alarm = true;
            short_focus_start = NaN;
        end
    end

    %% Iris gaze in Lizard distraction
    r_iris_x = lm(R_IRIS_IDX, 1);
    l_iris_x = lm(L_IRIS_IDX, 1);
    r_iris_y = lm(R_IRIS_IDX, 2);
    l_iris_y = lm(L_IRIS_IDX, 2);
    r_eye_cx = (lm(R_EYE_OUT,1) + lm(R_EYE_IN,1)) / 2;
    l_eye_cx = (lm(L_EYE_OUT,1) + lm(L_EYE_IN,1)) / 2;
    % Vertical eye centre from EAR up/down landmarks (normalised y)
    r_eye_cy = (lm(RE_IDX(2),2) + lm(RE_IDX(3),2) + lm(RE_IDX(5),2) + lm(RE_IDX(6),2)) / 4;
    l_eye_cy = (lm(LE_IDX(2),2) + lm(LE_IDX(3),2) + lm(LE_IDX(5),2) + lm(LE_IDX(6),2)) / 4;
    r_offset = r_iris_x - r_eye_cx;
    l_offset = l_iris_x - l_eye_cx;
    r_offset_y = r_iris_y - r_eye_cy;
    l_offset_y = l_iris_y - l_eye_cy;

    % Lizard detection: pure iris-offset test. Independent of head_away so
    % its accumulators are not reset by owl distraction; display priority
    % handles which state is shown. When eyes are closed the iris landmarks
    % are unreliable, so freeze the lizard state machine entirely (no
    % accumulate, no reset) until eyes reopen.
    lizard_away = ~eyes_closed && ...
                  (abs(r_offset)   > IRIS_THRESH_X || abs(l_offset)   > IRIS_THRESH_X || ...
                   abs(r_offset_y) > IRIS_THRESH_Y || abs(l_offset_y) > IRIS_THRESH_Y);

    if ~eyes_closed
        % Lizard long
        if lizard_away
            if isnan(lizard_away_start); lizard_away_start = t_now; end
            if (t_now - lizard_away_start) >= LONG_OWL_SEC
                lizard_alarm_long = true;
            end
        else
            lizard_away_start = NaN;
            lizard_alarm_long = false;
        end

        % Lizard short
        lizard_short_log(end+1,:) = [t_now, double(lizard_away)];
        lizard_short_log = lizard_short_log(lizard_short_log(:,1) >= t_now - SHORT_OWL_WIN, :);
        cumul_liz = 0;
        if size(lizard_short_log,1) >= 2
            dt_l = diff(lizard_short_log(:,1));
            cumul_liz = sum(dt_l .* lizard_short_log(1:end-1,2));
        end
        if lizard_alarm_short
            if ~lizard_away
                if isnan(lizard_focus_start); lizard_focus_start = t_now; end
                if (t_now - lizard_focus_start) >= SHORT_OWL_RESET
                    lizard_alarm_short = false;
                    lizard_focus_start = NaN;
                    lizard_short_log = zeros(0,2);  % flush to prevent immediate re-trigger
                end
            else
                lizard_focus_start = NaN;
            end
        else
            if cumul_liz >= SHORT_OWL_CUM
                lizard_alarm_short = true;
                lizard_focus_start = NaN;
            end
        end
    end

    %% Overall driver state (Sleep > Microsleep > Long > Short > Focused)
    if eye_alarm == 2
        state = 'Sleep';
    elseif eye_alarm == 1
        state = 'Microsleep';
    elseif long_alarm
        state = 'Distracted - Owl (long)';
    elseif lizard_alarm_long
        state = 'Distracted - Lizard (long)';
    elseif short_alarm
        state = 'Distracted - Owl (short)';
    elseif lizard_alarm_short
        state = 'Distracted - Lizard (short)';
    else
        state = 'Focused on the road';
    end
    t_compute = toc(cmp_t0);

    %% Compose output frame (skipped in HEADLESS)
    t_draw = 0;
    if ~HEADLESS
        draw_t0 = tic;
        out = drawROILines(frame, nose_cx, nose_cy, OOR_THRESH_X, OOR_THRESH_DY_D, OOR_THRESH_DY_U);
        out = drawLandmarks(out, lm, head_away, lizard_away, eyes_closed);   % each group reddens independently on its own raw signal
        out = drawPoseTriangle(out, lm(POSE_TRI_IDX, 1:2), frontal_pose);   % green when frontal, red otherwise
        if getappdata(hFig,'debug_on')
            out = insertText(out, [w/2, 5], ...
                sprintf(['EAR %.3f | irisR %+.3f/%+.3f  irisL %+.3f/%+.3f | ' ...
                         'nose %.3f/%.3f (d %+.3f/%+.3f)'], ...
                        ear, r_offset, r_offset_y, l_offset, l_offset_y, ...
                        nose_x, nose_y, nose_dx, nose_dy), ...
                'FontSize', 12, 'BoxColor', [0 0 0], 'BoxOpacity', 0.5, ...
                'TextColor', 'white', 'AnchorPoint', 'CenterTop');
            out = insertText(out, [w/2, 30], ...
                sprintf(['angles [eyeR %.1f, nose %.1f, eyeL %.1f] | ' ...
                         'd [%+.1f, %+.1f, %+.1f] deg | frontal %d'], ...
                        pose_angles(1), pose_angles(2), pose_angles(3), ...
                        pose_angles(1)-pose_angles0(1), ...
                        pose_angles(2)-pose_angles0(2), ...
                        pose_angles(3)-pose_angles0(3), frontal_pose), ...
                'FontSize', 12, 'BoxColor', [0 0 0], 'BoxOpacity', 0.5, ...
                'TextColor', 'white', 'AnchorPoint', 'CenterTop');
        end
        out = addOverlay(out, state, hr_bpm, snr_db);
        if RECORD; writeVideo(vw, out); end
        hImg = showFrame(hImg, out, hAx);
        drawnow limitrate;
        t_draw = toc(draw_t0);
    end

    %% Record per-frame timings
    if PROFILE
        prof_n = prof_n + 1;
        if prof_n > numel(prof_idx)
            % grow buffers in 20k chunks (rare path: long runs)
            grow = zeros(20000,1);
            prof_idx = [prof_idx; grow];     prof_t_now  = [prof_t_now;  grow];
            prof_capture = [prof_capture; grow]; prof_compute = [prof_compute; grow];
            prof_rppg = [prof_rppg; grow];   prof_hr      = [prof_hr;     grow];
            prof_draw = [prof_draw; grow];   prof_total   = [prof_total;  grow];
            prof_face = [prof_face; false(20000,1)];
        end
        prof_idx(prof_n)     = prof_n;
        prof_t_now(prof_n)   = t_now;
        prof_capture(prof_n) = t_capture;
        prof_compute(prof_n) = t_compute;
        prof_rppg(prof_n)    = t_rppg;
        prof_hr(prof_n)      = t_hr;
        prof_draw(prof_n)    = t_draw;
        prof_total(prof_n)   = toc(iter_t0);
        prof_face(prof_n)    = true;
    end
end

%% Write profile CSV
if PROFILE && prof_n > 0
    T = table( ...
        prof_idx(1:prof_n), prof_t_now(1:prof_n), prof_face(1:prof_n), ...
        prof_capture(1:prof_n), prof_compute(1:prof_n), prof_rppg(1:prof_n), ...
        prof_hr(1:prof_n), prof_draw(1:prof_n), prof_total(1:prof_n), ...
        'VariableNames', {'frame','t_now_s','face_ok', ...
            't_capture_s','t_compute_s','t_rppg_s','t_hr_s','t_draw_s','t_total_s'});
    writetable(T, PROFILE_CSV);
    fprintf('Profile CSV saved: %s (%d rows)\n', PROFILE_CSV, prof_n);
end

%% Cleanup 
if RECORD
    close(vw);
    fprintf('Stopped. Video saved to: %s\n', OUT_FILE);
else
    fprintf('Stopped. Recording disabled (RECORD=false).\n'); 
end
bridge.release();
try close(hFig); catch; end

%% helper functions

function handleKey(src, evt)
% Key bindings: C (re)calibrate, D toggle debug overlay, Q quit.
switch lower(evt.Key)
    case 'c'
        setappdata(src,'start_calib',true);
        setappdata(src,'recalibrate',true);
    case 'd'
        setappdata(src,'debug_on', ~getappdata(src,'debug_on'));
    case 'q'
        setappdata(src,'stop',true);
end
end

function [nose_cx, nose_cy, pose_angles0, hImg] = doCalibration(bridge, hAx, hImg, CALIB_SEC, NOSE_IDX, POSE_TRI_IDX)
% doCalibration  Run a CALIB_SEC-second baseline capture and return averages.
fprintf('Calibration: look forward for %.0f seconds...\n', CALIB_SEC);
nose_cx = 0.5; nose_cy = 0.5;
pose_angles0 = NaN(1,3);
N = ceil(CALIB_SEC * 60);
calib_xs  = zeros(1, N);
calib_ys  = zeros(1, N);
calib_ang = NaN(N, 3);
n = 0;
t0 = tic;
while toc(t0) < CALIB_SEC
    [frame, ~, w, lm] = getFrameAndLM(bridge);
    if ~isempty(lm)
        n = n + 1;
        calib_xs(n)    = lm(NOSE_IDX, 1);
        calib_ys(n)    = lm(NOSE_IDX, 2);
        calib_ang(n,:) = triAngles(lm(POSE_TRI_IDX, 1:2));
        frame = insertText(frame, [w/2, 30], ...
            sprintf('Calibrating... %.1f s', CALIB_SEC - toc(t0)), ...
            'FontSize',16,'BoxColor',[0 0 0],'BoxOpacity',0.6, ...
            'TextColor','white','AnchorPoint','CenterTop');
    end
    if ~isempty(frame) && ~isempty(hAx)
        hImg = showFrame(hImg, frame, hAx);
        drawnow limitrate;
    end
end
if n > 0
    nose_cx      = mean(calib_xs(1:n));
    nose_cy      = mean(calib_ys(1:n));
    pose_angles0 = mean(calib_ang(1:n,:), 1, 'omitnan');
end
fprintf('Baseline nose x=%.3f y=%.3f | angles [eyeR %.1f, nose %.1f, eyeL %.1f] deg\n', ...
        nose_cx, nose_cy, pose_angles0(1), pose_angles0(2), pose_angles0(3));
end

function [frame, h, w, lm] = getFrameAndLM(bridge)

lm = [];  frame = [];  h = 0;  w = 0;

try
    py_result = cell(bridge.capture_frame());
    py_bytes = py_result{1};
    h = double(py_result{2});
    w = double(py_result{3});
    if h == 0 || w == 0; return; end

    vec = uint8(py.array.array('B', py_bytes));
    frame = permute(reshape(vec, [3, w, h]), [3, 2, 1]);

    % Landmarks
    py_lm = bridge.detect_landmarks(py_bytes, int32(h), int32(w));
    coords = double(py.array.array('d', py_lm));
    if isempty(coords); return; end
    lm = reshape(coords, 3, [])';   % 478 x 3  [x y z]
catch

end
end

function hImg = showFrame(hImg, frame, hAx)
if nargin < 3; hAx = gca; end
if isempty(hImg)
    hImg = imshow(frame, 'Parent', hAx);
    set(hAx, 'Position', [0 0 1 1]);
else
    set(hImg, 'CData', frame);
end
end

function ang = triAngles(pts)
% triAngles  Interior angles (deg) at each vertex of a 3-point triangle.
%   pts : 3 x 2 normalised coordinates, ordered consecutively around the
%         triangle. Output is 1 x 3 in the same vertex order. Sum = 180.
ang = zeros(1,3);
for k = 1:3
    prev = pts(mod(k-2,3)+1, :);
    curr = pts(k, :);
    next = pts(mod(k,3)+1, :);
    v1 = prev - curr;
    v2 = next - curr;
    cosa = (v1*v2.') / max(eps, norm(v1)*norm(v2));
    cosa = max(-1, min(1, cosa));
    ang(k) = acosd(cosa);
end
end

function out = drawPoseTriangle(frame, pts_norm, frontal)
% drawPoseTriangle  Draw the 3-point pose triangle on the output frame.
[h, w, ~] = size(frame);
xy = round(pts_norm .* [w h]);
poly = reshape(xy.', 1, []);   % [x1 y1 x2 y2 x3 y3]
% Green when frontal, red when lateral
if frontal
    col = uint8([0 200 0]);
else
    col = uint8([220 0 0]);
end
out = insertShape(frame, 'Polygon', poly, 'LineWidth', 2, 'Color', col);
end

function out = drawROILines(frame, nose_cx, nose_cy, oor_x, oor_dy_d, oor_dy_u)
% drawROILines  Dashed black ROI boundary lines (2 vertical + 2 horizontal).
%   Marks the rectangle |x-nose_cx| <= oor_x, oor_dy_u <= y-nose_cy <= oor_dy_d.
out = frame;
[h, w, ~] = size(frame);
t   = 1;       % half line thickness (px) -> total 2t+1 = 3 px
dON = 10;      % dash length (px)
dOFF= 6;       % gap length (px)

xL = max(1, round((nose_cx - oor_x) * w));
xR = min(w, round((nose_cx + oor_x) * w));
yU = max(1, round((nose_cy + oor_dy_u) * h));
yD = min(h, round((nose_cy + oor_dy_d) * h));

% Vertical dashed lines (column constant, row varies)
for y0 = 1:(dON+dOFF):h
    y1 = min(h, y0 + dON - 1);
    out(y0:y1, max(1,xL-t):min(w,xL+t), :) = 0;
    out(y0:y1, max(1,xR-t):min(w,xR+t), :) = 0;
end
% Horizontal dashed lines (row constant, column varies)
for x0 = 1:(dON+dOFF):w
    x1 = min(w, x0 + dON - 1);
    out(max(1,yU-t):min(h,yU+t), x0:x1, :) = 0;
    out(max(1,yD-t):min(h,yD+t), x0:x1, :) = 0;
end
end
