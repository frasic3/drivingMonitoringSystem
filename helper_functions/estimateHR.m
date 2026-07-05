function [hr_bpm, snr_db] = estimateHR(rgb_buf, t_buf, bpm_range)
% estimateHR  Online rPPG heart rate via fastICA + FFT.
%   rgb_buf  : N x 3  mean face [R G B] per frame
%   t_buf    : N x 1  timestamps (seconds)
%   bpm_range: [min max] BPM, e.g. [45 165]
%
% Method: Van der Kooij & Naber 2019 (FastICA on band-pass filtered RGB).
%
% Returns:
%   hr_bpm : heart rate in BPM (NaN on failure)
%   snr_db : signal-to-noise ratio in dB. Defined as the ratio between the
%            power in a +/-6 BPM band around the spectral peak (plus its
%            first harmonic) and the remaining power inside the HR band of
%            interest, converted to decibels.
%
% Requires fastica.m from rppg/libraries (already on path in runDMS.m).

hr_bpm = NaN;
snr_db = NaN;
N = size(rgb_buf, 1);
if N < 60; return; end   % need at least ~2 s to start, 150 for reliable result

%% Resample to uniform grid at estimated frame rate
dt_med = median(diff(t_buf));
if dt_med <= 0 || dt_med > 1; dt_med = 1/30; end
fs = 1 / dt_med;
t_u = (t_buf(1) : dt_med : t_buf(end))';
if length(t_u) < 30; return; end

rgb_u = zeros(length(t_u), 3);
for c = 1:3
    rgb_u(:,c) = interp1(t_buf, rgb_buf(:,c), t_u, 'pchip');
end

%% Frequency band of interest
fo_lo = bpm_range(1) / 60;   % Hz
fo_hi = bpm_range(2) / 60;

%% Band-pass filter (keep heart-rate frequencies only)
Wn_lo = max(0.005, min(0.99, fo_lo / (fs/2)));
Wn_hi = max(0.010, min(0.99, fo_hi / (fs/2)));
[b_hp, a_hp] = butter(4, Wn_lo, 'high');
[b_lp, a_lp] = butter(4, Wn_hi, 'low');

sig = zeros(size(rgb_u));
for c = 1:3
    s = rgb_u(:,c) - mean(rgb_u(:,c));
    s = filtfilt(b_hp, a_hp, s);
    s = filtfilt(b_lp, a_lp, s);
    sig(:,c) = s;
end

%% FastICA decomposition (3 RGB channels -> 3 independent components)
% fastica signature: [icasig, A, W] = fastica(X, ...)
%   icasig = source signals (numIC x numSamples)
try
    [IC, ~, ~] = fastica(sig', ...
        'numOfIC', 3, 'verbose', 'off', 'stabilization', 'on', 'maxNumIterations', 200);
catch
    IC = sig';   % fallback: use filtered RGB directly
end
if isempty(IC); IC = sig'; end

%% FFT on each IC, pick component+frequency with highest peak power
M = size(IC, 2);
freqs = (0:M-1) * (fs / M);
f_mask = freqs >= fo_lo & freqs <= fo_hi;
f_roi  = freqs(f_mask);

best_hr = NaN;  best_pow = -Inf;  best_P_roi = [];
for k = 1:size(IC,1)
    P = abs(fft(IC(k,:) - mean(IC(k,:)))).^2 / M;
    P_roi = P(f_mask);
    if isempty(P_roi); continue; end
    [pmax, idx] = max(P_roi);
    if pmax > best_pow
        best_pow   = pmax;
        best_hr    = f_roi(idx) * 60;
        best_P_roi = P_roi;
    end
end
hr_bpm = best_hr;

%% SNR (dB): power in +/-6 BPM band around peak (+ 1st harmonic if inside ROI)
%  vs. remaining power inside the heart-rate band of interest.
if ~isnan(hr_bpm) && ~isempty(best_P_roi)
    f_bpm = f_roi * 60;          % ROI frequencies expressed in BPM
    band  = 6;                    % half-width of the signal band [BPM]
    sig_mask = abs(f_bpm - hr_bpm) <= band | ...
               abs(f_bpm - 2*hr_bpm) <= band;
    P_sig   = sum(best_P_roi(sig_mask));
    P_noise = sum(best_P_roi(~sig_mask));
    if P_noise > 0 && P_sig > 0
        snr_db = 10 * log10(P_sig / P_noise);
    end
end
end
