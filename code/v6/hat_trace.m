function t = hat_trace(H, LtL, a, S, W2)
% trace of the influence matrix W S (H + a^2 L'L)^-1 S' W, which tells GCV
% how many effective parameters the fit uses. Exact for short signals,
% estimated with 30 random probes (Hutchinson's method) for long ones,
% which costs 30 sparse solves instead of one per row.
m = size(S, 1);
M = H + a^2 * LtL;
if m <= 500
    B = S' * sqrt(W2);
    t = trace(B' * (M \ B));
else
    nProbe = 30; t = 0;
    B = S' * sqrt(W2);
    for k = 1:nProbe
        z = 2 * (rand(m, 1) > 0.5) - 1;        % random +/-1 vector
        t = t + z' * (B' * (M \ (B * z)));
    end
    t = t / nProbe;
end
end
