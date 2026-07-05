function S = analyzeProfile(csv_path, warmup_sec)
% analyzeProfile  Steady-state per-stage timing stats from runDMS profile CSV.
%   csv_path    : path to dms_timings.csv (produced when runDMS PROFILE=true)
%   warmup_sec  : seconds at the start to discard before computing stats
%                 (default: 5 s — covers the first rPPG HR update and any
%                  JIT/cache warm-up of MATLAB/Python bridge)
%
%   Returns a struct S with fields per stage holding [mean median std p95 max] in ms.
%   Also prints a formatted table to the command window.

if nargin < 2 || isempty(warmup_sec); warmup_sec = 5; end

T = readtable(csv_path);
n_total = height(T);
keep = T.t_now_s >= warmup_sec & T.face_ok;
T = T(keep, :);
n_keep = height(T);

stages = {'t_capture_s','t_compute_s','t_rppg_s','t_hr_s','t_draw_s','t_total_s'};
labels = {'capture','compute','rPPG','HR update','draw','total'};

fprintf('Profile: %s\n', csv_path);
fprintf('Frames total=%d  steady-state=%d  warmup=%.1fs\n', n_total, n_keep, warmup_sec);
fprintf('%-12s %8s %8s %8s %8s %8s\n', 'stage','mean[ms]','med[ms]','std[ms]','p95[ms]','max[ms]');
fprintf('%s\n', repmat('-',1,56));

S = struct();
for k = 1:numel(stages)
    if strcmp(stages{k}, 't_hr_s')
        x = T.(stages{k});
        x = x(x > 0);   % HR update runs only every RPPG_UPDATE_SEC, drop zeros
    else
        x = T.(stages{k});
    end
    if isempty(x); continue; end
    x_ms = x * 1000;
    m   = mean(x_ms);
    md  = median(x_ms);
    sd  = std(x_ms);
    p95 = prctile(x_ms, 95);
    mx  = max(x_ms);
    S.(labels{k}) = [m md sd p95 mx];
    fprintf('%-12s %8.2f %8.2f %8.2f %8.2f %8.2f\n', labels{k}, m, md, sd, p95, mx);
end

% Effective FPS from total iteration time
fps_mean = 1 / mean(T.t_total_s);
fps_p05  = 1 / prctile(T.t_total_s, 95);
fprintf('Effective FPS: mean=%.1f  worst5%%=%.1f\n', fps_mean, fps_p05);
end
