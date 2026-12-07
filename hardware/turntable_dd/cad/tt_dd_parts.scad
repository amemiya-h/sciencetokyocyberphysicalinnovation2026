// Direct-drive stepper turntable (turntable_dd) — printed parts
// Dead-simple alternative to the belt-drive rig in ../../turntable:
//   NEMA17 face-up inside a casing -> UDI-S hub on the motor shaft ->
//   platter (UDI-S socket, magnets) -> spindle -> record -> clamp puck.
// No bearings, belt or shaft to buy. The motor's own bearings carry the platter;
// wobble shows up in the images and is left to the software.
//
// Units mm. Assembly origin: z = 0 is the casing top (= UDI-S plate top),
// x/y = 0 on the motor axis.
//
// Printer: Bambu Lab P1S, PETG, 0.4 nozzle, 0.2 mm layers, 4 walls. Parts are
// exported in print orientation, no supports (see PRINT NOTES).
//   openscad -D 'part="casing"' -o stl/casing.stl tt_dd_parts.scad
// parts: "casing", "platter", "spindle_pin", "hub", "pod", "pod_cover", "fit_test", "fit_test_fine", "assembly"
//
// Reused unchanged from ../../turntable/cad/stl (rev E): clamp.stl,
// foot.stl (x6, TPU).
//
// udi.scad here is a vendored copy of the in-house UDI-S standard (rev A.1).
// Do not edit it here; change the standard and copy it over.

use <udi.scad>

part = "assembly";
$fn = 96;

// ---------------- key geometry ----------------
MOTOR_L   = 36;     // NEMA17 body length (our motor: 36). Casing height follows.
CABLE_W   = 18;     // cable slot width (connector 16 x 10, sticks out 7 from the motor side)
CABLE_H   = 16;     // cable slot height above the casing bottom
DECK_T    = 5;      // = UDI-S plate thickness
CASE_W    = 70;     // = UDI-S plate outline
WALL      = 4;
PILLAR    = 11;     // solid corner columns (feet below, M3 tap holes above)
CASE_H    = DECK_T + MOTOR_L + 3;      // 44
SEAT_Z    = 5;      // UDI-S seat plane above casing top (standard)

PLAT_D    = 90;     // supports the label area only (LP label ~100)
PLAT_T    = 7;      // thicker than rev E to hold the spindle nut
PLAT_Z    = 15;     // platter disk underside above the seat plane
SOCK_TOP  = 15;     // socket ceiling above seat (motor shaft tip is at 14)
// spindle: one printed pin, dropped in from underneath (through the UDI
// socket) before the platter goes on the hub. Clearance fits only, no press fit.
SPINDLE_D = 7.1;    // record centre hole 7.24
SPIN_CLR  = 0.10;   // radial clearance in the platter's guide hole (same as the UDI fit)
FLANGE_D  = 8.8;    // must pass the socket's narrowest width (9.0 + 2 x fit)
FLANGE_T  = 2.0;
SPIN_ABOVE = 9;     // spindle height above the platter (7 above the record, clamp bore is 8)
REC_T     = 2.0;    // record thickness at the label (assembly view only)

// electronics pod (part 4)
POD_T      = 6;     // tray thickness (rev E tray was 4; cover sits on top)
POD_FL_X   = 10.5;  // flange inner face, pod-local x (rev E cover tabs end at x = 10)
POD_FL_T   = 4;
POD_FL_H   = 34;
POD_Y0     = 27;  POD_Y1 = 96;      // pod-local y extent (cover is 31..92; gussets outside it)
POD_X0     = -74;
POD_BOLT_Y = 29.5;  // casing-global y of the 2 flange bolts
POD_BOLT_Z = 24;    // above casing bottom
UNO_X = -70;  UNO_Y = 34;           // same as rev E
UNO_HOLES = [[13.97, 2.54], [15.24, 50.8], [66.04, 7.62], [66.04, 35.56]];
COVER_TABS_Y = [40, 82];            // same as rev E
STACK_H    = 35;    // Uno + CNC shield + drivers + heatsinks, measured
STACK_CLR  = 8;     // headroom above the heatsinks (motor plug wires bend here)
STANDOFF_H = 6;     // Uno standoffs above the tray top
COVER_H    = STANDOFF_H + STACK_H + STACK_CLR + 2;   // 51, outside, from the tray top

M3_TAP = 2.5;  M3 = 3.4;  M4_FOOT = 4.5;
EF = 0.5;           // bed-edge chamfer

// ================= casing (part 1) =================
// Box around the motor; its top deck is a UDI-S NEMA17 plate. Motor goes in
// from below, 4 x M3 x 8 from the top (counterbored). Corner pillars take the
// rev E TPU feet from below and give 4 x M3 tap holes on the 60 mm standard
// pattern on top (skid arm, gantry spine, anything to the UDI frame standard).
// Open bottom for airflow; vertical vent slots; cable slot at the -x wall foot;
// 2 x M3 tap holes in the -x wall for the electronics pod.
// PRINT NOTES: deck (top face) on the bed, open bottom up. No supports.
module casing() {
    h = CASE_H;  c = CASE_W / 2;  ci = c - WALL;
    difference() {
        union() {
            difference() {
                translate([0, 0, -h]) rounded_box(CASE_W, h, 4);
                translate([-ci, -ci, -h - 1]) cube([2 * ci, 2 * ci, h - DECK_T + 1]);
            }
            for (sx = [-1, 1], sy = [-1, 1])
                translate([sx > 0 ? ci - PILLAR + WALL : -ci - WALL,
                           sy > 0 ? ci - PILLAR + WALL : -ci - WALL, -h])
                    cube([PILLAR, PILLAR, h - 0.01]);
        }
        // deck = UDI-S NEMA17 plate features
        translate([0, 0, -DECK_T]) {
            udi_plate_bore(DECK_T);
            for (x = [-1, 1], y = [-1, 1]) translate([x * 15.5, y * 15.5, 0]) {
                translate([0, 0, -0.01]) cylinder(h = DECK_T + 0.02, d = M3, $fn = 24);
                translate([0, 0, DECK_T - 2]) cylinder(h = 2.01, d = 6.2, $fn = 32);
            }
        }
        for (x = [-1, 1], y = [-1, 1]) {
            // standard frame pattern: M3 tap holes, 12 deep into the pillars
            translate([x * 30, y * 30, -12]) cylinder(h = 12.01, d = M3_TAP, $fn = 24);
            // rev E foot pins, from below
            translate([x * 29.5, y * 29.5, -h - 0.01]) cylinder(h = 4, d = M4_FOOT, $fn = 32);
        }
        // cable slot, -x wall, open at the bottom edge (lines up with the pod notch).
        // Mount the motor with its connector facing -x: the wires leave the
        // connector straight through this slot (only ~3 mm to the wall inside).
        translate([-c - 1, -CABLE_W / 2, -h - 0.01]) cube([WALL + 2, CABLE_W, CABLE_H]);
        // pod mount: 2 x M3 tap holes, horizontal, into the -x pillars
        for (y = [-1, 1])
            translate([-c - 0.01, y * POD_BOLT_Y, -h + POD_BOLT_Z]) rotate([0, 90, 0])
                cylinder(h = 12, d = M3_TAP, $fn = 24);
        // vertical vent slots on +/-y walls
        for (sy = [-1, 1], x = [-12, -4, 4, 12])
            translate([x - 1.5, sy * (c - WALL / 2) - (WALL + 2) / 2, -h + 8])
                cube([3, WALL + 2, MOTOR_L - 14]);
    }
}

module rounded_box(w, h, r) {
    hull() for (x = [-1, 1], y = [-1, 1])
        translate([x * (w / 2 - r), y * (w / 2 - r), 0]) {
            cylinder(r1 = r - EF, r2 = r, h = EF + 0.001);
            translate([0, 0, EF]) cylinder(r = r, h = h - EF);
        }
}

// ================= platter (part 2) =================
// UDI-S attachment: cone + trilobe socket + 3 magnets underneath, Ø90 disk on
// top. The spindle pin (part 2a) feeds up through the socket from underneath:
// its flange stops against the pocket ceiling, and its shaft slides up through
// the guide hole. Once the platter is on the hub, the flange is trapped (the
// motor shaft tip is 1 mm below it). Local z = 0 is the UDI seat plane.
// PRINT NOTES: disk top face on the bed (exported flipped). Guide hole, pocket
// and socket then all open upward; no bridges.
function plat_top() = PLAT_Z + PLAT_T;
module platter() {
    assert(FLANGE_D < 2 * (udi_R0() - udi_E()), "flange won't pass the socket");
    difference() {
        union() {
            translate([0, 0, udi_face_gap()])
                cylinder(h = PLAT_Z - udi_face_gap() + 0.01, d = udi_flange_d());
            translate([0, 0, PLAT_Z]) {
                cylinder(h = PLAT_T - EF, d = PLAT_D);
                translate([0, 0, PLAT_T - EF - 0.001])
                    cylinder(h = EF, d1 = PLAT_D, d2 = PLAT_D - 2 * EF);
            }
            translate([0, 0, PLAT_Z - 6]) cylinder(h = 6.01, d1 = udi_flange_d(), d2 = udi_flange_d() + 12);
        }
        udi_female_cut(depth = SOCK_TOP - udi_cone_L());
        // flange pocket above the socket ceiling
        translate([0, 0, SOCK_TOP - 0.01]) cylinder(h = FLANGE_T + 0.2 + 0.01, d = FLANGE_D + 0.4, $fn = 64);
        // guide hole, through the top
        translate([0, 0, SOCK_TOP]) cylinder(h = 30, d = SPINDLE_D + 2 * SPIN_CLR, $fn = 64);
        // entry chamfer on the top face (eases the record on, hides elephant's foot)
        translate([0, 0, plat_top() - 0.6]) cylinder(h = 0.61, d1 = SPINDLE_D + 2 * SPIN_CLR, d2 = SPINDLE_D + 1.4, $fn = 64);
    }
}

// ================= spindle pin (part 2a) =================
// Ø7.1 pin with a Ø8.8 foot flange. Stands SPIN_ABOVE above the platter.
// PRINT NOTES: upright, flange on the bed. 100 % infill (it's small).
module spindle_pin() {
    h = PLAT_T - FLANGE_T - 0.2 + SPIN_ABOVE;      // shaft length above the flange
    cylinder(h = FLANGE_T, d = FLANGE_D, $fn = 64);
    translate([0, 0, FLANGE_T - 0.01]) cylinder(h = h - 1.2 + 0.01, d = SPINDLE_D, $fn = 64);
    translate([0, 0, FLANGE_T + h - 1.2]) cylinder(h = 1.2, d1 = SPINDLE_D, d2 = SPINDLE_D - 2, $fn = 64);
}

// ================= hub (part 3) =================
// UDI-S NEMA17 hub, straight from the standard. Press on the D-shaft, M3 set
// screw on the flat (and/or epoxy). Magnets N face up.
module hub() { udi_hub(shaft_d = 5, flat = 0.5, face_to_seat = DECK_T + SEAT_Z, boss_h = 2); }

// ================= electronics pod (part 4) =================
// Tray for the Uno + CNC shield, same hole pattern as the rev E tray, so the
// cover (part 5, rev E cover resized to the measured stack) screws on with
// 2 x M3 x 8 self-tap through its tabs. A flange at the +x end bolts to the
// casing's -x wall (2 x M3 x 10). USB, DC jack and the supply terminal face
// outward (-x); everything sits under the record overhang (far corner r ~ 130).
// Two rev E feet under the outer end; the tray bottom is level with the casing's.
// Route the motor cable out through the casing/flange notch, along the tray
// edge, and in at the cover's open end.
// Pod-local coordinates = rev E tray coordinates (z = 0 tray underside).
// PRINT NOTES: underside on the bed, flange vertical. No supports.
module pod() {
    yc = (POD_Y0 + POD_Y1) / 2;
    xe = POD_FL_X + POD_FL_T;
    difference() {
        union() {
            translate([POD_X0, POD_Y0, 0]) cube([xe - POD_X0, POD_Y1 - POD_Y0, POD_T]);
            translate([POD_FL_X, POD_Y0, 0]) cube([POD_FL_T, POD_Y1 - POD_Y0, POD_FL_H]);
            // gussets at both ends of the flange
            for (y = [POD_Y0, POD_Y1 - 3])
                hull() {
                    translate([POD_FL_X - 0.01, y, 0]) cube([0.01, 3, POD_FL_H - 4]);
                    translate([POD_FL_X - 16, y, 0]) cube([16, 3, POD_T]);
                }
            for (h = UNO_HOLES) translate([UNO_X + h[0], UNO_Y + h[1], 0])
                cylinder(d = 6.5, h = POD_T + 6);
        }
        for (h = UNO_HOLES) translate([UNO_X + h[0], UNO_Y + h[1], 2]) cylinder(d = 2.9, h = 20, $fn = 24);
        for (y = COVER_TABS_Y) translate([5, y, 1]) cylinder(d = 2.9, h = 10, $fn = 24);
        // flange bolts to the casing, counterbored on the pod side
        for (sy = [-1, 1]) translate([POD_FL_X - 1, yc + sy * POD_BOLT_Y, POD_BOLT_Z]) rotate([0, 90, 0]) {
            cylinder(h = POD_FL_T + 2, d = M3, $fn = 24);
        }
        // cable notch, matches the casing slot
        translate([POD_FL_X - 1, yc - CABLE_W / 2, POD_T - 0.01]) cube([POD_FL_T + 2, CABLE_W, CABLE_H - POD_T]);
        // 2 rev E feet at the outer end
        for (y = [POD_Y0 + 6, POD_Y1 - 6]) translate([POD_X0 + 6, y, -0.01]) cylinder(h = 4, d = M4_FOOT, $fn = 32);
    }
}

// ================= electronics cover (part 5) =================
// Rev E cover resized to the measured stack (STACK_H). Solid top (heat shield
// for the record), vent slots on the +y side, open at the -x end for USB, DC
// jack and the shield's supply terminal. Two tabs at the +x end take
// M3 x 8 self-tapping into the pod tray. Pod-local coordinates.
// PRINT NOTES: top face on the bed (exported flipped). Tabs carry 45° gussets.
CV = [-72, 31, POD_T];  CS = [74, 61, COVER_H];
module pod_cover() {
    difference() {
        union() {
            translate([CV[0], CV[1], CV[2]]) hull()
                for (x = [4, CS[0] - 4], y = [4, CS[1] - 4]) translate([x, y, 0]) {
                    cylinder(r = 4, h = CS[2] - 1);
                    translate([0, 0, CS[2] - 1]) cylinder(r1 = 4, r2 = 3, h = 1);
                }
            for (y = COVER_TABS_Y) hull() {
                translate([CV[0] + CS[0] - 1, y - 5, CV[2]]) cube([0.01, 10, 11]);
                translate([CV[0] + CS[0] - 1, y - 5, CV[2]]) cube([9, 10, 3]);
            }
        }
        // hollow: 2 mm walls and top, open at -x and at the bottom
        translate([CV[0] - 1, CV[1] + 2, CV[2] - 1]) cube([CS[0] - 1, CS[1] - 4, CS[2] - 1]);
        // vent slots on the +y side
        for (x = [CV[0] + 10 : 8 : CV[0] + CS[0] - 14])
            hull() for (z = [CV[2] + 10, CV[2] + CS[2] - 12])
                translate([x, CV[1] + CS[1] - 3, z]) rotate([-90, 0, 0]) cylinder(d = 3.5, h = 4, $fn = 24);
        for (y = COVER_TABS_Y) translate([5, y, 0]) cylinder(d = M3, h = 40, $fn = 24);
    }
}

// pod placed against the casing (assembly coordinates)
module pod_placed() {
    translate([-CASE_W / 2 - POD_FL_X - POD_FL_T, -(POD_Y0 + POD_Y1) / 2, -CASE_H]) children();
}

// ================= parts out =================
if (part == "casing")   rotate([180, 0, 0]) casing();
if (part == "platter")  translate([0, 0, PLAT_Z + PLAT_T]) rotate([180, 0, 0]) platter();
if (part == "hub")      hub();
if (part == "spindle_pin") spindle_pin();
if (part == "fit_test") udi_fit_test();
if (part == "fit_test_fine") udi_fit_test([0.04, 0.07, 0.10]);
if (part == "pod")      pod();
if (part == "pod_cover") translate([0, 0, POD_T + COVER_H]) rotate([180, 0, 0]) pod_cover();

if (part == "assembly") {
    REF = "../../turntable/cad/stl/";
    color("gainsboro") casing();
    color("dimgray") translate([0, 0, -DECK_T - MOTOR_L]) {
        translate([-21.15, -21.15, 0]) cube([42.3, 42.3, MOTOR_L]);   // NEMA17
        translate([-21.15 - 7, -8, 1]) cube([7.01, 16, 10]);          // connector, facing -x
    }
    color("silver") translate([0, 0, -DECK_T]) cylinder(h = 24, d = 5);  // shaft
    translate([0, 0, SEAT_Z]) {
        color("orange") hub();
        color("steelblue") platter();
        color("white") translate([0, 0, SOCK_TOP + 0.2]) spindle_pin();
        color("black", 0.6) translate([0, 0, PLAT_Z + PLAT_T])
            difference() { cylinder(h = REC_T, d = 302); translate([0, 0, -1]) cylinder(h = 4, d = 7.24); }
        color("tan") translate([0, 0, PLAT_Z + PLAT_T + REC_T]) import(str(REF, "clamp.stl"));
    }
    for (x = [-1, 1], y = [-1, 1])
        color("dimgray") translate([x * 29.5, y * 29.5, -CASE_H - 8]) import(str(REF, "foot.stl"));
    pod_placed() {
        color("gainsboro") pod();
        color("seagreen", 0.9) translate([UNO_X + 2, UNO_Y + 2, POD_T + 6]) cube([64, 49, STACK_H]);  // stack envelope
        color("lightsteelblue", 0.5) pod_cover();
        for (y = [POD_Y0 + 6, POD_Y1 - 6])
            color("dimgray") translate([POD_X0 + 6, y, -8]) import(str(REF, "foot.stl"));
    }
}

// Heights above the table (with the rev E feet, 8 mm), MOTOR_L = 36:
//   casing top 52, seat plane 57, platter top 79, record top ~81, clamp top ~93,
//   electronics cover top 65.
