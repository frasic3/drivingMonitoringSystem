function out = addOverlay(frame, state, hr_bpm, snr_db)
% addOverlay  Burn driver state (bottom-right) and HR+SNR (bottom-left) onto frame.
%   state  : char string, one of the 5 DMS states
%   hr_bpm : scalar BPM (NaN until first estimate)
%   snr_db : scalar rPPG signal-to-noise ratio in dB (NaN until first estimate)

if nargin < 4; snr_db = NaN; end
out = frame;
[h, w, ~] = size(frame);

switch state
    case 'Focused on the road',         col = [  0 200   0];
    case 'Distracted - Owl (short)',    col = [255   0   0];
    case 'Distracted - Owl (long)',     col = [200   0   0];
    case 'Distracted - Lizard (short)', col = [255   0   0];
    case 'Distracted - Lizard (long)',  col = [200   0   0];
    case 'Microsleep',                  col = [255 140   0];
    case 'Sleep',                       col = [180   0 180];
    otherwise,                          col = [255 255 255];
end

% Bottom-right: driver state
out = insertText(out, [w-5, h-5], state, ...
    'FontSize', 14, 'BoxColor', col, 'BoxOpacity', 0.65, ...
    'TextColor', 'white', 'AnchorPoint', 'RightBottom');

% Bottom-left: SNR (above) and heart rate (below)
if isnan(hr_bpm)
    hr_str = 'HR: -- BPM';
else
    hr_str = sprintf('HR: %3.0f BPM', hr_bpm);
end
if isnan(snr_db)
    snr_str = 'SNR: -- dB';
else
    snr_str = sprintf('SNR: %+.1f dB', snr_db);
end
out = insertText(out, [5, h-5], hr_str, ...
    'FontSize', 14, 'BoxColor', [0 0 0], 'BoxOpacity', 0.65, ...
    'TextColor', 'white', 'AnchorPoint', 'LeftBottom');
out = insertText(out, [5, h-30], snr_str, ...
    'FontSize', 14, 'BoxColor', [0 0 0], 'BoxOpacity', 0.65, ...
    'TextColor', 'white', 'AnchorPoint', 'LeftBottom');
end
