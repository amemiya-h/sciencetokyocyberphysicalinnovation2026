function [xs, info] = tikhonov_centreline(d, w, method, opts)
%TIKHONOV_CENTRELINE  Regularised centreline from raw edge midpoints.
%   [xs, info] = TIKHONOV_CENTRELINE(d, w, method, opts) solves
%
%       xs = argmin  || W (S x - d) ||^2  +  alpha^2 || L x ||^2
%
%   d       nRows x 1 raw centre positions (um); NaN = row with no edge pair
%   w       nRows x 1 weights (e.g. 1, or a confidence score); [] = all 1
%   method  how alpha is chosen:
%             'gcv'          generalised cross-validation (default)
%             'discrepancy'  residual = noise level (opts.sigma, or estimated)
%             'lcurve'       corner of the L-curve
%             'audio'        cut-off set by physics: opts.fMax (Hz),
%                            opts.grooveSpeed (m/s), opts.dy (um)
%             a number       use that alpha directly
%   opts    optional struct: sigma, fMax, grooveSpeed, dy, alphas, order
%
%   S picks out the rows with a detection, so gaps are filled by the fit
%   itself (no separate interpolation). L is the 2nd-difference operator
%   (opts.order = 1 for 1st differences). Large alpha = smooth line (bias),
%   small alpha = noisy line (variance).
%
%   info: alpha, method, sigma, and for the curve-based methods the tested
%   alphas with their residual norms, solution semi-norms and GCV values.

if nargin < 2 || isempty(w), w = ones(size(d)); end
if nargin < 3 || isempty(method), method = 'gcv'; end
if nargin < 4, opts = struct(); end
if ~isfield(opts, 'order'), opts.order = 2; end
if ~isfield(opts, 'alphas'), opts.alphas = logspace(-2, 4, 49); end

d = d(:); w = w(:);
n = numel(d);
ok = ~isnan(d) & ~isnan(w) & w > 0;
m = nnz(ok);
if m < opts.order + 1
    error('tikhonov_centreline:fewRows', 'Too few detected rows.');
end

% Sparse operators: S (m x n) selects detected rows, W weights them,
% L (n-order x n) takes 1st or 2nd differences along the groove
S = sparse(1:m, find(ok), 1, m, n);
W2 = spdiags(w(ok).^2, 0, m, m);
if opts.order == 1
    L = spdiags([-ones(n,1) ones(n,1)], 0:1, n-1, n);
else
    L = spdiags([ones(n,1) -2*ones(n,1) ones(n,1)], 0:2, n-2, n);
end
H = S' * W2 * S;
LtL = L' * L;
rhs = S' * W2 * d(ok);
solve = @(a) (H + a^2 * LtL) \ rhs;
resid = @(x) sqrt(sum(w(ok).^2 .* (x(ok) - d(ok)).^2));

info.method = method;
if isnumeric(method)
    alpha = method;
    info.method = 'fixed';
else
    switch lower(method)
        case 'audio'
            % Filter factor 1/(1 + alpha^2 (2 - 2cos w)^order), w in radians
            % per row: it is 0.5 at the cut-off wc when
            % alpha = (2 - 2cos wc)^(-order/2)  (~ 1/wc^order)
            wc = 2 * pi * opts.fMax * (opts.dy * 1e-6) / opts.grooveSpeed;
            alpha = (2 - 2 * cos(wc))^(-opts.order / 2);
        case {'gcv', 'discrepancy', 'lcurve'}
            A = opts.alphas;
            rn = zeros(size(A)); sn = rn; g = rn;
            for k = 1:numel(A)
                x = solve(A(k));
                rn(k) = resid(x);
                sn(k) = norm(L * x);
                if strcmpi(method, 'gcv')
                    g(k) = m * rn(k)^2 / (m - hat_trace(H, LtL, A(k), S, W2))^2;
                end
            end
            info.alphas = A; info.residualNorm = rn; info.solutionNorm = sn;
            switch lower(method)
                case 'gcv'
                    info.gcv = g;
                    [~, k] = min(g);
                case 'discrepancy'
                    if isfield(opts, 'sigma')
                        sigma = opts.sigma;
                    else
                        sigma = estimate_noise(d(ok), opts.order);
                    end
                    info.sigma = sigma;
                    target = sqrt(sum(w(ok).^2)) * sigma;   % ~ ||W e||
                    k = find(rn <= target, 1, 'last');      % largest alpha
                    if isempty(k), k = 1; end
                case 'lcurve'
                    k = lcurve_corner(log(rn), log(sn));
            end
            alpha = A(k);
        otherwise
            error('tikhonov_centreline:method', 'Unknown method "%s".', method);
    end
end
xs = solve(alpha);
info.alpha = alpha;
end
