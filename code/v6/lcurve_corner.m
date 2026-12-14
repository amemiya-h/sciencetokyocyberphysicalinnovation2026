function k = lcurve_corner(lr, ls)
% Point of maximum curvature of the curve (log residual, log semi-norm)
dr = gradient(lr); ds = gradient(ls);
ddr = gradient(dr); dds = gradient(ds);
kappa = (dr .* dds - ddr .* ds) ./ (dr.^2 + ds.^2).^1.5;
kappa([1 end]) = -Inf;
[~, k] = max(kappa);
end
