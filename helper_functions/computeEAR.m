function ear = computeEAR(p)
% computeEAR  Eye Aspect Ratio from 6 landmark points in PIXEL coordinates.
%   p : 6x2 matrix  [x_px  y_px] in order:
%       p(1) outer corner, p(2) upper-outer, p(3) upper-inner,
%       p(4) inner corner, p(5) lower-inner, p(6) lower-outer.
%   EAR = (||p2-p6|| + ||p3-p5||) / (2 * ||p1-p4||)
%   Typical values: ~0.25-0.35 open, <0.20 closed.
v1  = norm(p(2,:) - p(6,:));
v2  = norm(p(3,:) - p(5,:));
h   = norm(p(1,:) - p(4,:));
if h < 1e-8
    ear = 0;
else
    ear = (v1 + v2) / (2 * h);
end
end
