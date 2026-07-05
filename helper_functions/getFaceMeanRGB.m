function mean_rgb = getFaceMeanRGB(frame, lm)
% getFaceMeanRGB  Mean R,G,B over an adaptive skin-segmentation mask.
%   Builds a per-frame mask from MediaPipe FaceMesh polygons (face oval minus
%   eyes, eyebrows and lips) intersected with a YCbCr skin-tone classifier.
%   This replaces the previous fixed central-band ROI, which (i) could include
%   hair, eyebrows, mouth or background pixels, (ii) was insensitive to head
%   rotation and (iii) treated all pixels with equal weight regardless of
%   whether they actually carried a pulsatile signal.
%
%   frame   : H x W x 3  uint8  RGB image
%   lm      : 478 x 3 normalised landmark matrix [x y z]
%   mean_rgb: 1 x 3 double  [R G B]  (NaN on failure / too few skin pixels)

mean_rgb = [NaN NaN NaN];
if isempty(lm); return; end
[h, w, ~] = size(frame);

% MediaPipe FaceMesh index sets (0-based -> +1 for MATLAB)
FACE_OVAL = [10 338 297 332 284 251 389 356 454 323 361 288 397 365 379 ...
             378 400 377 152 148 176 149 150 136 172 58 132 93 234 127 ...
             162 21 54 103 67 109] + 1;
RIGHT_EYE = [33 7 163 144 145 153 154 155 133 173 157 158 159 160 161 246] + 1;
LEFT_EYE  = [263 249 390 373 374 380 381 382 362 398 384 385 386 387 388 466] + 1;
LIPS_OUT  = [61 146 91 181 84 17 314 405 321 375 291 409 270 269 267 0 ...
             37 39 40 185] + 1;
R_BROW    = [46 53 52 65 55 70 63 105 66 107] + 1;
L_BROW    = [276 283 282 295 285 300 293 334 296 336] + 1;

% Normalised -> pixel coordinates
xs = lm(:,1) * w;
ys = lm(:,2) * h;

% Geometric mask: face oval minus features
maskFace = poly2mask(xs(FACE_OVAL), ys(FACE_OVAL), h, w);

maskFeat = poly2mask(xs(RIGHT_EYE), ys(RIGHT_EYE), h, w) | ...
           poly2mask(xs(LEFT_EYE),  ys(LEFT_EYE),  h, w) | ...
           poly2mask(xs(LIPS_OUT),  ys(LIPS_OUT),  h, w);
maskFeat = imdilate(maskFeat, strel('disk', 4));   % safety margin around lids/lips

maskBrow = poly2mask(xs(R_BROW), ys(R_BROW), h, w) | ...
           poly2mask(xs(L_BROW), ys(L_BROW), h, w);
maskBrow = imdilate(maskBrow, strel('disk', 6));   % eyebrows are thin; widen

maskGeom = maskFace & ~(maskFeat | maskBrow);
if ~any(maskGeom(:)); return; end

% YCbCr skin classifier (Chai & Ngan 1999 ranges)
ycbcr = rgb2ycbcr(frame);
Cb = ycbcr(:,:,2);
Cr = ycbcr(:,:,3);
maskSkin = (Cr >= 133 & Cr <= 173) & (Cb >= 77 & Cb <= 127);

mask = maskGeom & maskSkin;
if nnz(mask) < 200; return; end   % too few skin pixels -> unreliable mean

R = double(frame(:,:,1));
G = double(frame(:,:,2));
B = double(frame(:,:,3));
mean_rgb = [mean(R(mask)), mean(G(mask)), mean(B(mask))];
end
