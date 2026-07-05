function frame = drawLandmarks(frame, lm, owl_active, lizard_active, eyes_closed)
% drawLandmarks  Draw eye-lid curve, iris ring, pupil dot, and nose markers.
%   Eye-lid contour points are joined by a smooth periodic spline curve.
%   The 4 iris ring points are joined by a closed spline. The pupil centre
%   is drawn as a small filled dot.
%   Base colour is green; groups turn red when their condition is active:
%     eyes_closed   -> eye-lid curve red
%     lizard_active -> iris ring + pupil red
%     owl_active    -> nose-tip dots red

if nargin < 3; owl_active    = false; end
if nargin < 4; lizard_active = false; end
if nargin < 5; eyes_closed   = false; end
if isempty(lm); return; end
[h, w, ~] = size(frame);

%% --- Landmark groups (MediaPipe 0-based → MATLAB 1-based rows) ----------
LEFT_EYE    = [362 382 381 380 374 373 390 249 263 466 388 387 386 385 384 398] + 1;
RIGHT_EYE   = [ 33   7 163 144 145 153 154 155 133 173 157 158 159 160 161 246] + 1;
L_IRIS_RING = [474 475 476 477] + 1;
R_IRIS_RING = [469 470 471 472] + 1;
L_IRIS_CTR  = 473 + 1;
R_IRIS_CTR  = 468 + 1;
NOSE_TIP    = [ 45   4 275] + 1;

r_pupil = 1.5;
r_nose  = 1.5;
lw_lid  = 1;
lw_iris = 1;

%% --- Colours ------------------------------------------------------------
if eyes_closed;   eye_col  = 'red'; else; eye_col  = 'green'; end
if lizard_active; iris_col = 'red'; else; iris_col = 'green'; end
if owl_active;    nose_col = 'red'; else; nose_col = 'green'; end

%% --- Eye-lid: closed spline through 16 contour points -------------------
frame = drawClosedSpline(frame, lm(LEFT_EYE,  1:2) .* [w h], eye_col, lw_lid);
frame = drawClosedSpline(frame, lm(RIGHT_EYE, 1:2) .* [w h], eye_col, lw_lid);

%% --- Iris ring: closed spline through 4 ring points ---------------------
frame = drawClosedSpline(frame, lm(L_IRIS_RING, 1:2) .* [w h], iris_col, lw_iris);
frame = drawClosedSpline(frame, lm(R_IRIS_RING, 1:2) .* [w h], iris_col, lw_iris);

%% --- Pupil centres ------------------------------------------------------
frame = insertShape(frame, 'FilledCircle', ...
    [lm(L_IRIS_CTR,1)*w  lm(L_IRIS_CTR,2)*h  r_pupil; ...
     lm(R_IRIS_CTR,1)*w  lm(R_IRIS_CTR,2)*h  r_pupil], ...
    'Color', iris_col, 'Opacity', 1.0);

%% --- Nose tip dots ------------------------------------------------------
frame = insertShape(frame, 'FilledCircle', ...
    [lm(NOSE_TIP,1)*w  lm(NOSE_TIP,2)*h  repmat(r_nose, numel(NOSE_TIP), 1)], ...
    'Color', nose_col, 'Opacity', 1.0);
end

function frame = drawClosedSpline(frame, pts, col, lw)
% drawClosedSpline  Periodic spline through Nx2 pixel points; draws as polygon.
N = size(pts, 1);
if N < 2; return; end
ptsP = [pts; pts(1,:)];                          % wrap to close loop
tP   = (1:N+1).';
tt   = linspace(1, N+1, max(64, 12*N)).';        % oversample for smoothness
xx   = interp1(tP, ptsP(:,1), tt, 'pchip');
yy   = interp1(tP, ptsP(:,2), tt, 'pchip');
poly = reshape([xx yy].', 1, []);
frame = insertShape(frame, 'Polygon', poly, ...
    'Color', col, 'LineWidth', lw, 'Opacity', 1.0);
end
