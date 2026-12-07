function source = physics_frame_source(disc, geom, scene)
%PHYSICS_FRAME_SOURCE  Video frames of a turning record, any lights and camera.
%   source = physics_frame_source(disc, geom, scene)
%
%   Renderer for forward_model_physics.m. Simple geometry, physical light:
%
%   GEOMETRY  V-groove: two straight walls at scene.wallDeg from horizontal,
%     a small flat bottom, sharp edges at the land. The true edges move
%     with the music (synthetic_groove_edges), so the truth is the same as
%     in the groupmate's test.
%
%   LIGHT  Each light is a point source at a position vector you choose;
%     the camera sits at another position vector. For every surface point:
%       l = direction to the light, v = direction to the camera, n = normal
%     - single (mirror) reflection: the beam leaves along r = 2(n.l)n - l,
%       spread by surface roughness (rms slope scene.roughDeg doubles on
%       reflection); the lens catches the part inside its acceptance cone
%       asin(NA) around v. Strength = Fresnel reflectance of vinyl at the
%       incidence angle.
%     - double bounce: a 90-degree V is a corner reflector across the
%       groove: after both walls the beam leaves along (-l_t, l_r, l_z) in
%       groove coordinates (t along, r across), strength R1 x R2.
%     - diffuse: rho x (n.l) x NA^2 (a Lambertian surface into the lens cone)
%     - shadows: a groove point is lit only if the straight line to the
%       light leaves through the groove's opening (exact for a V, which
%       is convex); points the camera cannot see are reported.
%     Irradiance from each light falls as intensity / distance^2.
%
%   OPTICS AND CAMERA  Gaussian blur (diffraction 0.21 lambda/NA and lens
%     aberration), pixel integration over sub-samples, optional motion
%     blur, glare, shot noise, read noise, 8-bit quantisation. The image
%     itself is an orthographic (telecentric) view from above; the camera
%     position only sets the viewing direction used for reflection.
%
%   Coordinates (mm), origin at the image centre on the record surface:
%     x = along the image columns (the groove direction)
%     y = along the image rows (across the grooves)
%     z = up from the record surface
%
%   geom fields (turntable and camera placement):
%     pixelSizeUm        um per pixel on the record
%     framesPerRev       video frames per record revolution
%     radiusMm           radius of the record at the image centre
%     spindleDirection   'up' or 'down': side of the image the record centre is on
%     motionDirection    'left' or 'right': way the groove moves through the image
%     playbackDirection  true = the record turns in playback direction
%   scene fields: see the defaults below and forward_model_physics.m.

scene = fill(scene, struct('frameSize', [400 128], 'numFrames', 1400, 'startAngle', 0, ...
    'seed', 1, 'camera', [0 0 50], 'lights', [0 0 50 1], 'NA', 0.15, ...
    'wavelengthUm', 0.55, 'aberrationUm', 1.0, 'n', 1.53, 'roughDeg', 3, ...
    'diffuse', 0.02, 'doubleBounce', true, 'wallDeg', 45, 'bottomFlatUm', 2, ...
    'fullWell', 6000, 'readNoise', 3, 'bits', 8, 'glare', 0.03, 'dustPerMm2', 0, ...
    'dustUm', [2 10], 'exposureFraction', 0, 'blurSamples', 3, 'sub', 3, ...
    'precompute', false, 'exposureLevel', []));

c.disc = disc; c.geom = geom; c.scene = scene;
c.dust = make_dust(geom, scene);
% Exposure: land at the image centre sets 80% of full scale (unless given)
landLevel = point_radiance([0 0 0], [0 0 1], scene, false);
if isempty(scene.exposureLevel), scene.exposureLevel = landLevel; end
c.landLevel = scene.exposureLevel;
c.scene = scene;
c.scale = 0.8 * scene.fullWell / ((1 + scene.glare) * c.landLevel);

source.numFrames = scene.numFrames;
source.frameSize = scene.frameSize;
source.info = struct('landLevel', landLevel, 'scene', scene);
if scene.precompute
    state = rng; rng(scene.seed);
    frames = zeros([scene.frameSize, scene.numFrames], 'uint8');
    t0 = tic;
    for k = 1:scene.numFrames
        frames(:, :, k) = uint8(255 * render(k, c));
        if mod(k, 250) == 0
            fprintf('  rendered %d of %d frames (%.0f s)\n', k, scene.numFrames, toc(t0));
        end
    end
    rng(state);
    source.read = @(k) double(frames(:, :, k)) / 255;
else
    source.read = @(k) render(k, c);
end
end


% =====================================================================
function frame = render(k, c)
geom = c.geom; sc = c.scene;
H = sc.frameSize(1); W = sc.frameSize(2); s = sc.sub;
p = geom.pixelSizeUm; pMm = p * 1e-3;
rows = ((1:H*s)' - 0.5) / s + 0.5 - (H + 1) / 2;          % pixel units, centred
cols = ((1:W*s) - 0.5) / s + 0.5 - (W + 1) / 2;
rowSign = 1 - 2 * strcmpi(geom.spindleDirection, 'down');
motionSign = 2 * strcmpi(geom.motionDirection, 'right') - 1;
turnSign = 2 * geom.playbackDirection - 1;
along = geom.radiusMm + rowSign * rows * pMm;          % radial distance of each row
across = cols * pMm;
radius = sqrt(along.^2 + across.^2);
X = repmat(cols * pMm, H*s, 1);                            % image coordinates (mm)
Y = repmat(rows * pMm, 1, W*s);
% unit radial direction at every point, in image coordinates
er_x = across ./ radius;  er_y = rowSign * along ./ radius;
frameAngle = 2 * pi / geom.framesPerRev;
if sc.exposureFraction > 0
    offsets = ((1:sc.blurSamples) - (sc.blurSamples + 1) / 2) / sc.blurSamples ...
              * sc.exposureFraction * frameAngle;
else
    offsets = 0;
end
B = 0;
for o = offsets
    angle = sc.startAngle + turnSign * ((k - 1) * frameAngle + o - motionSign * atan2(across, along));
    B = B + surface_radiance(radius, angle, X, Y, er_x, er_y, c);
end
B = B / numel(offsets);

% Optics: Gaussian blur on the fine grid, then integrate over each pixel
sigmaPx = blur_sigma(sc) / (p / s);
if sigmaPx > 0.2
    half = ceil(3 * sigmaPx);
    g = exp(-(-half:half).^2 / (2 * sigmaPx^2));  g = g / sum(g);
    B = conv2(g, g, pad_rep(B, half), 'valid');
end
B = squeeze(mean(mean(reshape(B, s, H, s, W), 1), 3));
B = B + sc.glare * c.landLevel;
% Camera
e = B * c.scale;
e = e + sqrt(max(e, 0)) .* randn(size(e)) + sc.readNoise * randn(size(e));
levels = 2^sc.bits - 1;
frame = round(min(max(e / sc.fullWell, 0), 1) * levels) / levels;
end


function B = surface_radiance(radius, angle, X, Y, er_x, er_y, c)
% Height, normal and class (land / wall / bottom) of every point, then light
disc = c.disc; sc = c.scene;
pitchMm = disc.pitchUm * 1e-3;
wobble = disc.eccentricityUm * 1e-3 * cos(angle);
turn0 = round((disc.startRadiusMm + wobble - radius) / pitchMm - angle / (2*pi));
u = zeros(size(radius));  w = zeros(size(radius));  inG = false(size(radius));
for dt = -1:1
    [inner, outer] = synthetic_groove_edges(disc, angle + 2*pi*(turn0 + dt));
    here = radius > inner & radius < outer;
    centre = (inner + outer) / 2;
    u(here) = radius(here) - centre(here);                % mm from the groove centre (across)
    w(here) = (outer(here) - inner(here)) / 2;            % half-width at the surface
    inG = inG | here;
end
tb = tand(sc.wallDeg);
flat = inG & abs(u) * 1e3 < sc.bottomFlatUm / 2;
wall = inG & ~flat;
Z = zeros(size(radius));
Z(wall) = -(w(wall) - abs(u(wall))) * tb;
Z(flat) = -(w(flat) - sc.bottomFlatUm / 2e3) * tb;
% normal: walls tilt towards the groove centre (+r on the inner wall)
nr = zeros(size(radius));
nr(wall) = -sign(u(wall)) * sind(sc.wallDeg);
nz = ones(size(radius));  nz(wall) = cosd(sc.wallDeg);
N = cat(3, nr .* er_x, nr .* er_y, nz);
P = cat(3, X, Y, Z);
B = point_radiance(P, N, sc, true, struct('inG', inG, 'wall', wall, 'u', u, 'w', w, ...
    'Z', Z, 'er_x', er_x, 'er_y', er_y));
% dust: matte specks, stuck to the disc
if ~isempty(c.dust.x)
    Xd = radius .* cos(angle);  Yd = radius .* sin(angle);
    cx = mean(Xd(:)); cy = mean(Yd(:));
    reach = max(hypot(Xd(:) - cx, Yd(:) - cy)) + max(c.dust.r);
    near = find(hypot(c.dust.x - cx, c.dust.y - cy) < reach);
    dustLevel = 0.3 * sc.diffuse * sc.NA^2 * sum(sc.lights(:, 4) ./ sum(sc.lights(:, 1:3).^2, 2));
    for n = near(:).'
        B((Xd - c.dust.x(n)).^2 + (Yd - c.dust.y(n)).^2 <= c.dust.r(n)^2) = dustLevel;
    end
end
end


function B = point_radiance(P, N, sc, useGroove, g)
% Light reaching the camera from points P (..x3) with normals N (..x3)
if ndims(P) == 2, P = reshape(P, 1, 1, 3); N = reshape(N, 1, 1, 3); end
V = unit(reshape(sc.camera, 1, 1, 3) - P);
nv = dot3(N, V);
a = asin(sc.NA);                                  % lens acceptance half-angle
s1 = 2 * deg2rad(sc.roughDeg);                    % beam spread after one bounce
s2 = 2 * sqrt(2) * deg2rad(sc.roughDeg);          % after two bounces
B = zeros(size(P, 1), size(P, 2));
for i = 1:size(sc.lights, 1)
    Lp = reshape(sc.lights(i, 1:3), 1, 1, 3);
    D = Lp - P;  d2 = sum(D.^2, 3);  L = unit(D);
    E = sc.lights(i, 4) ./ d2;                    % irradiance falls as 1/distance^2
    nl = dot3(N, L);
    lit = nl > 0;
    if useGroove                                  % shadow: must leave through the opening
        lr = L(:, :, 1) .* g.er_x + L(:, :, 2) .* g.er_y;  lz = L(:, :, 3);
        uExit = g.u - g.Z ./ max(lz, 1e-9) .* lr;
        lit = lit & (~g.inG | (lz > 0 & abs(uExit) < g.w));
    end
    % single mirror bounce
    R = 2 * nl .* N - L;
    alpha = acos(min(max(dot3(R, V), -1), 1));
    spec = fresnel(acosd(min(max(nl, 0), 1)), sc.n) .* collect(alpha, s1, a);
    diffuse = sc.diffuse * max(nl, 0) * sc.NA^2;
    Bi = E .* (spec + diffuse) .* lit;
    % double bounce in a 90-degree V (corner reflector across the groove)
    if useGroove && sc.doubleBounce && abs(sc.wallDeg - 45) < 1e-9
        lr = L(:, :, 1) .* g.er_x + L(:, :, 2) .* g.er_y;
        lt_x = L(:, :, 1) - lr .* g.er_x;  lt_y = L(:, :, 2) - lr .* g.er_y;   % along-groove part
        O = cat(3, -lt_x + lr .* g.er_x, -lt_y + lr .* g.er_y, L(:, :, 3));
        alpha2 = acos(min(max(dot3(O, V), -1), 1));
        th1 = acosd(min(abs(nl), 1));
        db = fresnel(th1, sc.n) .* fresnel(90 - th1, sc.n) .* collect(alpha2, s2, a);
        Bi = Bi + E .* db .* g.wall;
    end
    B = B + Bi;
end
B(nv <= 0) = 0;
end


function P = collect(alpha, s, a)
% Share of a reflected beam (centre alpha from the camera direction,
% Gaussian spread s per axis) that falls inside the lens cone (half-angle a)
P = 0.5 * (erf((a - alpha) / (s * sqrt(2))) - erf((-a - alpha) / (s * sqrt(2)))) ...
    .* erf(a / (s * sqrt(2)));
end

function R = fresnel(thetaDeg, n)
ci = cosd(thetaDeg);  st = sind(thetaDeg) / n;  ct = sqrt(max(1 - st.^2, 0));
rs = ((ci - n * ct) ./ (ci + n * ct)).^2;
rp = ((ct - n * ci) ./ (ct + n * ci)).^2;
R = (rs + rp) / 2;
end

function d = dot3(A, B), d = sum(A .* B, 3); end
function U = unit(A), U = A ./ sqrt(sum(A.^2, 3)); end
function s = blur_sigma(sc), s = sqrt((0.21 * sc.wavelengthUm / sc.NA)^2 + sc.aberrationUm^2); end

function A = pad_rep(A, h)
A = [repmat(A(1, :), h, 1); A; repmat(A(end, :), h, 1)];
A = [repmat(A(:, 1), 1, h), A, repmat(A(:, end), 1, h)];
end

function dust = make_dust(geom, sc)
halfH = sc.frameSize(1) / 2 * geom.pixelSizeUm * 1e-3;
rIn = geom.radiusMm - halfH - 0.2;  rOut = geom.radiusMm + halfH + 0.2;
state = rng; rng(sc.seed + 1000);
n = round(sc.dustPerMm2 * pi * (rOut^2 - rIn^2));
r = sqrt(rIn^2 + rand(n, 1) * (rOut^2 - rIn^2));  th = 2*pi * rand(n, 1);
dust.x = r .* cos(th);  dust.y = r .* sin(th);
dust.r = exp(log(sc.dustUm(1)) + diff(log(sc.dustUm)) * rand(n, 1)) * 1e-3;
rng(state);
end

function s = fill(s, defaults)
f = fieldnames(defaults);
for k = 1:numel(f)
    if ~isfield(s, f{k}) || isempty(s.(f{k})), s.(f{k}) = defaults.(f{k}); end
end
end
