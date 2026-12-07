function [inner, outer, centre] = synthetic_groove_edges(disc, angle)
% Defines the true edge radii of the simulated groove.
%   disc = record description 
%   angle = unwound playback angle in radians 
%   inner, outer  radius (mm) of the spindle-side and rim-side edge, where
%   each wall meets the land; centre = their mean

time   = angle / (2*pi) * 60 / disc.rpm;               % playback time (s)
centre = disc.startRadiusMm - disc.pitchUm * 1e-3 * angle / (2*pi) ...
         + disc.eccentricityUm * 1e-3 * cos(angle);
half   = disc.grooveWidthUm * 1e-3 / 2;
inner  = centre - half + sqrt(2) * 1e-3 * disc.leftUm(time);
outer  = centre + half + sqrt(2) * 1e-3 * disc.rightUm(time);
centre = (inner + outer) / 2;
end
