// =====================================================================
//  UDI-S  —  Universal Drive Interface, size S, rev A
//  In-house standard. Read README.md before changing anything.
//  Units: mm. Library file: `use <udi.scad>` from part files.
// =====================================================================
//
//  Coordinate convention (all modules):
//    z = 0  is the SEAT PLANE = top face of the hub flange.
//    +z     points away from the motor.
//
//  Every value in the "STANDARD" block is frozen for rev A.
//  Changing one makes a new revision (rev B) — old hubs and
//  attachments would no longer be guaranteed to fit.
// =====================================================================

// ---------------- STANDARD (frozen, rev A) ----------------
function udi_R0()        = 5.0;    // trilobe mean radius   -> 9.0 min / 11.0 max across
function udi_E()         = 0.5;    // trilobe eccentricity
function udi_cone_L()    = 2.0;    // cone height above seat plane
function udi_cone_d1()   = 11.6;   // cone diameter at its top (z = cone_L)
function udi_cone_half() = 15;     // cone half-angle, degrees
function udi_cone_d0()   = udi_cone_d1() + 2 * udi_cone_L() * tan(udi_cone_half()); // ~12.67 at seat
function udi_shank_L()   = 8.0;    // trilobe shank length above cone
function udi_lead()      = 0.6;    // lead-in chamfer at shank tip
function udi_flange_d()  = 26.0;
function udi_flange_t()  = 3.0;
function udi_mag_d()     = 5.0;    // 5 x 2 mm N35-N52 disc magnets
function udi_mag_t()     = 2.0;
function udi_mag_pcd()   = 20.0;
function udi_mag_n()     = 3;      // at 0 / 120 / 240 deg (first one on +x)
function udi_face_gap()  = 0.5;    // attachment bottom face sits this far above seat plane
function udi_seat_h()    = 5.0;    // seat plane height above the mount-plate TOP face
function udi_plate_t()   = 5.0;    // mount plate thickness
function udi_plate_w()   = 70.0;   // mount plate outline (square)
function udi_plate_bolt()= 60.0;   // 4x M3 on this square -> frame
// -----------------------------------------------------------

// ---------------- PRINT FITS (tune per printer) ----------------
UDI_FIT_DEFAULT  = 0.10;  // radial clearance, trilobe socket (per side). 0.10 tested OK on P1S/PETG 2026-11-18 (slightly loose)
UDI_CONE_FIT     = -0.03; // female cone slightly tight so the cone, not the face, seats
UDI_MAG_FIT      = 0.10;  // radial clearance on magnet pockets (glue them)
UDI_BORE_FIT     = 0.10;  // radial, hub bore on the motor shaft. Was -0.05 (press): shaft didn't go in (P1S/PETG, 2026-11-19). Set screw/epoxy holds the hub.
UDI_HOLE_M3      = 3.4;   // M3 clearance
UDI_TAP_M3       = 2.5;   // M3 self-tap into plastic
// ---------------------------------------------------------------

$fn = 96;

// ---------- 2D trilobe profile, r(t) = R0 + E cos(3t) ----------
module udi_profile2d(offs = 0) {
    n = 180;
    polygon([for (i = [0 : n - 1])
        let(t = 360 * i / n, r = udi_R0() + udi_E() * cos(3 * t) + offs)
        [r * cos(t), r * sin(t)]]);
}

// ---------- 2D shaft section ----------
//  flat     : depth of the D-flat (0 = round)
//  double   : two opposite flats (28BYJ-48 style)
//  flats sit on +x (and -x if double)
module udi_shaft2d(d, flat = 0, double = false) {
    intersection() {
        circle(d = d);
        if (flat > 0)
            translate([-(double ? d / 2 - flat : d), -d])
                square([double ? d - 2 * flat : d + d / 2 - flat, 2 * d]);
        else
            circle(d = d);
    }
}

// ---------- male interface: flange + cone + trilobe shank ----------
//  (magnet pockets open on the flange top, z = 0)
module udi_male() {
    difference() {
        union() {
            translate([0, 0, -udi_flange_t()]) cylinder(h = udi_flange_t(), d = udi_flange_d());
            cylinder(h = udi_cone_L(), d1 = udi_cone_d0(), d2 = udi_cone_d1());
            translate([0, 0, udi_cone_L()])
                intersection() {
                    linear_extrude(udi_shank_L()) udi_profile2d();
                    union() {
                        cylinder(h = udi_shank_L() - udi_lead(), r = 20);
                        translate([0, 0, udi_shank_L() - udi_lead()])
                            cylinder(h = udi_lead(),
                                     r1 = udi_R0() + udi_E(),
                                     r2 = udi_R0() + udi_E() - udi_lead());
                    }
                }
        }
        udi_magnet_pockets(top = true);
    }
}

// ---------- female interface: subtract this from an attachment ----------
//  Cuts cone + trilobe socket (through, to z = depth) + magnet pockets
//  that open on the attachment's bottom face (z = face_gap).
module udi_female_cut(depth = 30, fit = UDI_FIT_DEFAULT, magnets = true) {
    // cone (extended slightly below the face so the cut is clean)
    translate([0, 0, -0.01])
        cylinder(h = udi_cone_L() + 0.02,
                 d1 = udi_cone_d0() + 2 * UDI_CONE_FIT,
                 d2 = udi_cone_d1() + 2 * UDI_CONE_FIT);
    // trilobe socket, through
    translate([0, 0, udi_cone_L() - 0.01])
        linear_extrude(depth) udi_profile2d(fit);
    // lead-in chamfer at the socket mouth (bottom face) is the cone itself.
    if (magnets) udi_magnet_pockets(top = false);
}

// magnet pockets: top=true -> in hub flange, opening up at z=0
//                 top=false -> in attachment, opening down at z=face_gap
module udi_magnet_pockets(top = true) {
    depth = udi_mag_t() + 0.1;
    for (i = [0 : udi_mag_n() - 1])
        rotate(i * 360 / udi_mag_n())
            translate([udi_mag_pcd() / 2, 0, top ? -depth : udi_face_gap() - 0.01])
                cylinder(h = depth + 0.01, d = udi_mag_d() + 2 * UDI_MAG_FIT, $fn = 48);
}

// ---------- motor-specific hub ----------
//  shaft_d, flat, double : shaft section
//  face_to_seat          : motor mounting face -> seat plane. With the
//                          standard plate (motor under a 5 mm plate) this
//                          is plate_t + seat_h = 10.
//  boss_h                : height of the motor's centring boss
//  bore_fit              : radial; negative = press fit (default UDI_BORE_FIT)
//  setscrew              : radial M3 self-tap hole aimed at the flat
module udi_hub(shaft_d = 5, flat = 0.5, double = false,
               face_to_seat = 10, boss_h = 2, boss_clear = 0.5,
               spacer_d = 16, bore_fit = UDI_BORE_FIT, setscrew = true) {
    z_bot   = -(face_to_seat - boss_h - boss_clear);   // hub underside
    spacerH = -udi_flange_t() - z_bot;
    assert(spacerH >= 0, "face_to_seat too small for this motor's boss");
    difference() {
        union() {
            udi_male();
            // conical spacer under the flange: prints without support
            if (spacerH > 0)
                translate([0, 0, z_bot])
                    cylinder(h = spacerH + 0.01, d1 = spacer_d,
                             d2 = min(udi_flange_d(), spacer_d + 2 * spacerH));
        }
        // shaft bore, through
        translate([0, 0, z_bot - 1])
            linear_extrude(face_to_seat + udi_cone_L() + udi_shank_L() + 2)
                offset(delta = bore_fit) udi_shaft2d(shaft_d, flat, double);
        // entry chamfer at the hub underside (bed side: elephant's foot)
        translate([0, 0, z_bot - 0.01])
            cylinder(h = 0.8, d1 = shaft_d + 2 * bore_fit + 1.4, d2 = shaft_d + 2 * bore_fit, $fn = 48);
        // radial set screw on +x (the flat)
        if (setscrew && spacerH >= 3.5)
            translate([0, 0, z_bot + min(spacerH, 4.5) / 2])
                rotate([0, 90, 0]) cylinder(h = 20, d = UDI_TAP_M3, $fn = 24);
    }
}

// ---------- GT2 (2 mm pitch) toothed ring, approximate profile ----------
function gt2_pd(teeth) = teeth * 2 / PI;
module gt2_ring2d(teeth) {
    od = gt2_pd(teeth) - 0.508;
    offset(r = 0.15) offset(delta = -0.15)
    difference() {
        circle(d = od, $fn = teeth * 8);
        for (i = [0 : teeth - 1])
            rotate(i * 360 / teeth)
                translate([od / 2 - 0.195, 0]) circle(r = 0.555, $fn = 24);
    }
}

// ---------- UDI GT2 pulley (attachment) ----------
//  Bottom (magnet face) prints on the bed.
//  Belt centre line = seat plane + udi_pulley_beltline().
function udi_pulley_beltline() = 7.5;
module udi_gt2_pulley(teeth = 30, belt_w = 6, fit = UDI_FIT_DEFAULT) {
    root_d = gt2_pd(teeth) - 0.508 - 1.5;
    sock_d = 2 * (udi_R0() + udi_E() + fit);
    assert(root_d - sock_d >= 3.2,
           str("Too few teeth for UDI-S: need >= 26 (got ", teeth, ")"));
    band   = belt_w + 1;
    z_boss = udi_face_gap();
    boss_t = 2.5;
    fl_d   = gt2_pd(teeth) + 3;
    z_band = z_boss + boss_t + 1;                  // lower flange 1 mm
    difference() {
        union() {
            translate([0, 0, z_boss]) cylinder(h = boss_t, d = udi_flange_d());
            translate([0, 0, z_boss + boss_t]) cylinder(h = 1, d = fl_d);
            translate([0, 0, z_band]) linear_extrude(band) gt2_ring2d(teeth);
            // top flange with 45 deg underside (no support)
            translate([0, 0, z_band + band]) {
                cylinder(h = 1.5, d1 = root_d, d2 = fl_d);
                translate([0, 0, 1.5]) cylinder(h = 0.8, d = fl_d);
            }
        }
        udi_female_cut(depth = 30, fit = fit);
    }
    echo(str("UDI pulley ", teeth, "T: belt centre at seat + ",
             z_band + band / 2, " mm (standard ", udi_pulley_beltline(), ")"));
}

// ---------- NEMA 17 centre bore for a plate of thickness t (z = 0..t) ----------
//  Ø22.4 boss pocket from below (centres the motor), then a 45° flare to
//  Ø28 at the top for hub clearance. Prints either way up without support.
module udi_plate_bore(t = 5) {
    translate([0, 0, -0.01]) cylinder(h = 2.21, d = 22.4);
    translate([0, 0, 2.2]) cylinder(h = 2.8, d1 = 22.4, d2 = 28);
    translate([0, 0, 5 - 0.01]) cylinder(h = max(t - 5, 0) + 0.02, d = 28);
}

// ---------- standard mount plate, NEMA 17 ----------
//  Plate top face = frame reference. Motor bolts up from underneath
//  (screws from the top, heads counterbored).
module udi_plate_nema17() {
    t = udi_plate_t();
    difference() {
        translate([-udi_plate_w() / 2, -udi_plate_w() / 2, 0])
            cube([udi_plate_w(), udi_plate_w(), t]);
        udi_plate_bore(t);
        // motor screws, 31 mm square, counterbored from top
        for (x = [-1, 1], y = [-1, 1]) translate([x * 15.5, y * 15.5, 0]) {
            translate([0, 0, -0.01]) cylinder(h = t + 0.02, d = UDI_HOLE_M3, $fn = 24);
            translate([0, 0, t - 2]) cylinder(h = 2.01, d = 6.2, $fn = 32);
        }
        // frame bolts, standard pattern
        for (x = [-1, 1], y = [-1, 1])
            translate([x * udi_plate_bolt() / 2, y * udi_plate_bolt() / 2, -0.01])
                cylinder(h = t + 0.02, d = UDI_HOLE_M3, $fn = 24);
    }
}

// ---------- fit-test coupon ----------
//  One short male plug + three socket rings (fit 0.10 / 0.15 / 0.20,
//  marked with 1 / 2 / 3 notches). Pick the ring that slides on by hand
//  with no rock, then set UDI_FIT_DEFAULT to that value.
//  Pass other fits for a finer second round, e.g. [0.04, 0.07, 0.10].
module udi_fit_test(fits = [0.10, 0.15, 0.20]) {
    // plug: flange + cone + 5 mm of shank
    intersection() {
        translate([0, 0, udi_flange_t()]) udi_male();
        cylinder(h = udi_flange_t() + udi_cone_L() + 5, r = 20);
    }
    for (i = [0 : 2])
        translate([32 + i * 30, 0, 0])
            difference() {
                cylinder(h = 6, d = 22);
                translate([0, 0, -udi_face_gap()]) udi_female_cut(depth = 10, fit = fits[i], magnets = false);
                for (k = [0 : i])
                    rotate(90 + k * 12) translate([11, 0, 3]) cube([2, 1.2, 7], center = true);
            }
}
