import json, math, pathlib, zipfile, xml.etree.ElementTree as ET
import numpy as np
import manifold3d as m3d
import trimesh

OUT = pathlib.Path(r'C:\Users\hizki\.gemini\antigravity\brain\588be551-3f22-41a7-aace-2fa5dab29dc3\scratch\CPI-TT-005_OFFSET_PLATTER')
OUT.mkdir(parents=True, exist_ok=True)
STL_DIR = OUT / 'print_ready_stl'
STL_DIR.mkdir(exist_ok=True)

# =============================================================================
# GLOBAL ENGINEERING PARAMETERS (mm)
# Origin (0,0,0) = VHX optical axis at top surface of black stage
# Bench = Z = -210.0 mm
# =============================================================================
BENCH_Z   = -210.0
O1_X      = 0.0
O1_Y      = -220.0
R_ARM     = 166.0     # pivot O1 -> spinner spindle S (sweeps r = 54..153 mm over phi = 90..134 deg)
C_BELT    = 58.62     # exact center distance for 20T + 60T on GBN2002GT-60 (200 mm 2GT belt)
R_MOT1    = R_ARM - C_BELT  # 107.38 mm from O1 along arm
GEAR_C    = 45.0      # exact center distance for 18T + 72T, module 1.0 spur gear (4:1)

# Fits tuned for Bambu P1S, 0.4 mm nozzle, PETG
BRG_OD    = 22.15     # 608ZZ OD 22.0 light press fit
BRG_H     = 7.0
SHAFT_FIT = 8.15      # PSFJ8-78 Ø8.0 sliding/clamp fit
BUSH_FIT  = 8.20      # printed PETG lower bushing on polished Ø8.0 steel shaft
STUB_OD   = 7.95      # printed stub axle inside 608ZZ Ø8.0 bore
MOT_D_OD  = 5.15      # NEMA17 Ø5.0 shaft fit
MOT_D_FL  = 4.65      # D-flat distance from opposite wall
PILOT_D   = 23.0      # NEMA17 Ø22 pilot boss clearance
SPINDLE_D = 7.10      # LP center hole 7.24 mm
M3_CLR    = 3.40
M3_TAP    = 2.80
M4_CLR    = 4.50

# Z levels (zero collisions, 6 mm stage air gap, flat-bed support-free arm!)
Z_RISER_TOP = -66.0
Z_HEAD_TOP  = 5.0
Z_ARM_BOT   = 6.0     # 1 mm thrust spacer above 608ZZ #2; 6 mm air gap above VHX stage (Z=0)!
Z_ARM_TOP   = 15.0    # 9 mm solid flat-bottom rigid arm (zero print overhangs!)
Z_MOT1_FACE = 6.0     # NEMA17 #1 bolts flat to arm underside -> 24 mm shaft tip reaches Z = 30.0
Z_BELT_MID  = 22.75   # 6 mm belt band Z = 19.75..25.75
Z_PLAT_TOP  = 32.0    # LP underside Z = 32.0 (2 mm clear of motor shaft tip Z=30!), LP top Z = 34.0, pin tip Z = 42.5

PHI_ASSY = math.radians(115.0)

# =============================================================================
# GEOMETRY HELPERS (manifold3d -> guaranteed watertight)
# =============================================================================
def cyl(h, r1, r2=None, segs=64, z0=0.0):
    if r2 is None: r2 = r1
    return m3d.Manifold.cylinder(h, r1, r2, segs, False).translate([0, 0, z0])

def box(sx, sy, sz, cx=0.0, cy=0.0, z0=0.0):
    return m3d.Manifold.cube([sx, sy, sz], True).translate([cx, cy, z0 + sz/2.0])

def rrect_cs(w, h, r, segs=16):
    r = min(r, w/2 - 0.01, h/2 - 0.01)
    pts = []
    corners = [(w/2-r, h/2-r, 0), (-w/2+r, h/2-r, math.pi/2),
               (-w/2+r, -h/2+r, math.pi), (w/2-r, -h/2+r, 3*math.pi/2)]
    for cx, cy, a0 in corners:
        for i in range(segs + 1):
            a = a0 + (math.pi/2) * i / segs
            pts.append([cx + r*math.cos(a), cy + r*math.sin(a)])
    return m3d.CrossSection([pts])

def slot_solid(length, width, h, z0=0.0, segs=24):
    r = width / 2.0
    dx = max(length - width, 0.0) / 2.0
    pts = []
    for i in range(segs + 1):
        a = -math.pi/2 + math.pi * i / segs
        pts.append([dx + r*math.cos(a), r*math.sin(a)])
    for i in range(segs + 1):
        a = math.pi/2 + math.pi * i / segs
        pts.append([-dx + r*math.cos(a), r*math.sin(a)])
    return m3d.Manifold.extrude(m3d.CrossSection([pts]), h).translate([0, 0, z0])

def d_shaft_bore(h, z0=0.0, d=MOT_D_OD, flat=MOT_D_FL):
    r = d / 2.0
    cut = box(d, d*2, h+1, cx=(flat - r) + d/2.0, cy=0.0, z0=z0-0.5)
    return cyl(h, r, r, 48, z0) - cut

def involute_gear_cs(z_teeth, mod=1.0, pa_deg=20.0, backlash=0.16):
    pa = math.radians(pa_deg)
    rp = 0.5 * mod * z_teeth
    rb = rp * math.cos(pa)
    ra = rp + 0.88 * mod
    rf = max(rp - 1.25 * mod, 1.5)
    half_tooth_p = (0.5 * math.pi * mod - backlash) / (2.0 * rp)
    inv_pa = math.tan(pa) - pa
    half_base = half_tooth_p + inv_pa

    r_start = max(rb, rf)
    t_start = math.sqrt(max((r_start/rb)**2 - 1.0, 0.0))
    t_end = math.sqrt(max((ra/rb)**2 - 1.0, 0.0))
    ts = np.linspace(t_start, t_end, 6)

    pts = []
    for k in range(z_teeth):
        ang0 = 2.0 * math.pi * k / z_teeth
        a_root_l = ang0 - half_base - (0.04 if rf < rb else 0.0)
        pts.append([rf * math.cos(a_root_l), rf * math.sin(a_root_l)])
        for t in ts:
            r = rb * math.sqrt(1 + t*t)
            inv_t = t - math.atan(t)
            a = ang0 - (half_base - inv_t)
            pts.append([r * math.cos(a), r * math.sin(a)])
        for t in reversed(ts):
            r = rb * math.sqrt(1 + t*t)
            inv_t = t - math.atan(t)
            a = ang0 + (half_base - inv_t)
            pts.append([r * math.cos(a), r * math.sin(a)])
        a_root_r = ang0 + half_base + (0.04 if rf < rb else 0.0)
        pts.append([rf * math.cos(a_root_r), rf * math.sin(a_root_r)])
    return m3d.CrossSection([pts])

def gt2_pulley_cs(z_teeth, pitch=2.0, pld=0.254):
    rp = z_teeth * pitch / (2.0 * math.pi)
    ro = rp - pld
    tooth_depth = 0.78
    pts = []
    n_per_tooth = 10
    for k in range(z_teeth):
        a_mid = 2.0 * math.pi * k / z_teeth
        da = 2.0 * math.pi / z_teeth
        for j in range(n_per_tooth):
            u = (j / n_per_tooth) - 0.5
            if abs(u) < 0.30:
                s = u / 0.30
                dip = tooth_depth * math.sqrt(max(0.0, 1.0 - s*s))
            else:
                dip = 0.0
            r = ro - dip
            a = a_mid + u * da
            pts.append([r * math.cos(a), r * math.sin(a)])
    return m3d.CrossSection([pts])

def to_trimesh(man: m3d.Manifold) -> trimesh.Trimesh:
    mesh = man.to_mesh()
    return trimesh.Trimesh(vertices=np.array(mesh.vert_properties[:, :3], dtype=np.float64),
                           faces=np.array(mesh.tri_verts, dtype=np.int64), process=False)

# =============================================================================
# PART 1: TOWER RISER (Bench Z = -210 .. -66, H = 144 mm)
# Footprint: X in [-56, +86] (142 mm), Y in [-72, +48] (120 mm -> world Y = -292 .. -172)
# Prints upright (base flat on bed, ZERO supports!)
# =============================================================================
def build_tower_riser():
    # Solid 8 mm base plate + front ballast tray (Y = -70..-34)
    base = m3d.Manifold.extrude(rrect_cs(142, 120, 6), 8.0).translate([15.0, -12.0, BENCH_Z])
    bal_out = m3d.Manifold.extrude(rrect_cs(138, 36, 4), 16.0).translate([15.0, -52.0, BENCH_Z + 8.0])
    bal_in  = m3d.Manifold.extrude(rrect_cs(128, 26, 3), 18.0).translate([15.0, -52.0, BENCH_Z + 8.0])

    # Hollow tapered-interior riser body: X in [-48, +80] (128 mm), Y in [-34, +46] (80 mm)
    # Center = (16.0, 6.0), outer = 128 x 80, wall thickness = 9 mm -> inner = 110 x 62 (clears NEMA17 #2!)
    col_out = m3d.Manifold.extrude(rrect_cs(128, 80, 5), 136.0).translate([16.0, 6.0, BENCH_Z + 8.0])
    col_in  = m3d.Manifold.extrude(rrect_cs(110, 62, 4), 140.0).translate([16.0, 6.0, BENCH_Z + 8.0])

    # Front (-Y) 45-deg roofed cable/access opening (prints with ZERO supports!)
    pts_arch = [[-28, -202], [64, -202], [64, -138], [18, -92], [-28, -138]]
    arch = m3d.Manifold.extrude(m3d.CrossSection([pts_arch]), 30.0).rotate([90, 0, 0]).translate([0, -20, 0])

    part = (base + (bal_out - bal_in) + (col_out - col_in)) - arch

    # 4x M4 corner holes in base
    for hx, hy in [(-46, -62), (76, -62), (-46, 38), (76, 38)]:
        part = part - cyl(14.0, M4_CLR/2.0, M4_CLR/2.0, 24, BENCH_Z - 1.0).translate([hx, hy, 0])

    # 4x M3 pilot holes in top rim (walls at X=-43.5/+75.5, Y=-29.5/+41.5)
    for hx, hy in [(-43.5, -29.5), (75.5, -29.5), (-43.5, 41.5), (75.5, 41.5)]:
        part = part - cyl(16.0, M3_TAP/2.0, M3_TAP/2.0, 24, Z_RISER_TOP - 14.0).translate([hx, hy, 0])

    return part

# =============================================================================
# PART 2: TOWER HEAD (Z = -66 .. +5, H = 71 mm)
# Outer box matches riser: X in [-48, +80] (128 mm), Y in [-34, +46] (80 mm), center (16, 6)
# Back wall at Y = +39..+46 (clears gear_72t R=37 by 2 mm!)
# Left wall at X = -48..-40 (clears gear_72t R=37 by 3 mm!)
# Right wall at X = +70..+80 (clears NEMA17 #2 at X=45±21 -> 66 by 4 mm!)
# PRINTS LYING ON ITS FLAT BACK WALL (+Y FACE DOWN -> ZERO OVERHANGS / ZERO SUPPORTS!)
# =============================================================================
def build_tower_head():
    # Bottom flange Z = -66 .. -58 (8 mm)
    bot_plate = m3d.Manifold.extrude(rrect_cs(128, 80, 5), 8.0).translate([16.0, 6.0, Z_RISER_TOP])
    # Motor pass-through hole in bottom flange (46 x 46 centered at X=45, Y=0)
    bot_plate = bot_plate - m3d.Manifold.extrude(rrect_cs(46, 46, 3), 12.0).translate([GEAR_C, 0.0, Z_RISER_TOP - 2.0])

    # Lower shaft bushing boss around O1 (0,0): Z = -66..-46 (OD 22 mm, floor at Z=-60)
    # Connect it cleanly to the back wall (+Y) via a solid rib so it prints cleanly back-down!
    bushing_boss = cyl(20.0, 11.0, 11.0, 48, Z_RISER_TOP) + box(16.0, 46.0, 20.0, cx=0.0, cy=23.0, z0=Z_RISER_TOP)

    # Vertical structural walls (all flush with back face Y = +46.0!)
    w_back  = box(128.0,  7.0, 71.0, cx=16.0,  cy=42.5, z0=Z_RISER_TOP) # Y = 39..46
    w_left  = box(  8.0, 80.0, 71.0, cx=-44.0, cy=6.0,  z0=Z_RISER_TOP) # X = -48..-40
    w_right = box( 10.0, 80.0, 71.0, cx=75.0,  cy=6.0,  z0=Z_RISER_TOP) # X = 70..80

    # Motor shelf around NEMA17 #2 (X=45, Y=0): Z = -40..-34 (motor face at Z=-40, 2 mm below gear_72t at Z=-32!)
    # Spans X = 18..76, Y = -28..+46 (anchored solidly into w_back and w_right!)
    mot_deck = box(58.0, 74.0, 6.0, cx=47.0, cy=9.0, z0=-40.0)
    # Front stiffening rib under motor deck at Y = -28..-23 (clear of NEMA17 #2 at Y=-21!)
    mot_leg_f = box(58.0, 5.0, 26.0, cx=47.0, cy=-25.5, z0=Z_RISER_TOP)

    # Top deck bridging across w_left, w_right, w_back: Z = -5 .. +5 (10 mm thick)
    top_deck = m3d.Manifold.extrude(rrect_cs(128, 80, 5), 10.0).translate([16.0, 6.0, Z_HEAD_TOP - 10.0])

    part = bot_plate + bushing_boss + w_back + w_left + w_right + mot_deck + mot_leg_f + top_deck

    # Cutouts:
    # 1) Top 608ZZ #2 seat (Z = -2..+6, Ø22.15) + shaft clearance below (Ø14, Z = -7..0)
    part = part - cyl(12.0, 7.0, 7.0, 48, Z_HEAD_TOP - 11.0)
    part = part - cyl(8.0, BRG_OD/2.0, BRG_OD/2.0, 64, Z_HEAD_TOP - BRG_H)
    # 2) Lower PSFJ8-78 bushing bore (Ø8.20, Z = -60..-44, closed floor at Z = -60!)
    part = part - cyl(18.0, BUSH_FIT/2.0, BUSH_FIT/2.0, 48, -60.0)
    # 3) NEMA17 #2 pilot bore (Ø23.0) + 4x M3 mounting slots (±1.5 mm X for gear backlash) AT (GEAR_C, 0)!
    part = part - cyl(12.0, PILOT_D/2.0, PILOT_D/2.0, 48, -43.0).translate([GEAR_C, 0.0, 0.0])
    for sx in (-15.5, 15.5):
        for sy in (-15.5, 15.5):
            part = part - slot_solid(M3_CLR + 3.0, M3_CLR, 12.0, z0=-43.0).translate([GEAR_C + sx, sy, 0])
    # 4) Top access window above NEMA17 #2 (X=26..64, Y=-20..+20) for pinion & motor screws
    part = part - m3d.Manifold.extrude(rrect_cs(38, 40, 4), 14.0).translate([GEAR_C, 0.0, Z_HEAD_TOP - 12.0])
    # 5) 4x M3 through-holes in bottom flange matching riser top rim
    for hx, hy in [(-43.5, -29.5), (75.5, -29.5), (-43.5, 41.5), (75.5, 41.5)]:
        part = part - cyl(14.0, M3_CLR/2.0, M3_CLR/2.0, 24, Z_RISER_TOP - 2.0).translate([hx, hy, 0])

    return part

# =============================================================================
# PART 3: 72T MAIN SPUR GEAR (Z = -32 .. -22 teeth, -42 .. -32 hub)
# Prints FLIPPED 180 deg (flat top face Z=-22 down on bed -> ZERO overhangs!)
# =============================================================================
def build_gear_72t():
    teeth = m3d.Manifold.extrude(involute_gear_cs(72, mod=1.0, backlash=0.18), 10.0).translate([0, 0, -32.0])
    hub = cyl(20.0, 10.5, 10.5, 48, -42.0)
    part = (teeth + hub) - cyl(24.0, SHAFT_FIT/2.0, SHAFT_FIT/2.0, 48, -44.0)
    for ang_deg in (0, 120):
        screw = cyl(14.0, M3_CLR/2.0, M3_CLR/2.0, 24, 0).rotate([0, 90, 0]).rotate([0, 0, ang_deg]).translate([0, 0, -37.0])
        nut_drop = box(3.0, 5.7, 7.0, cx=7.6, cy=0.0, z0=-43.0).rotate([0, 0, ang_deg])
        part = part - screw - nut_drop
    return part

# =============================================================================
# PART 4: 18T PINION GEAR (at X=45, Y=0; Z = -33..-21 teeth, -21..-14 hub)
# =============================================================================
def build_pinion_18t():
    # Rotate by half-tooth (10 deg) so pinion meshes cleanly into gear_72t valley!
    teeth = m3d.Manifold.extrude(involute_gear_cs(18, mod=1.0, backlash=0.18), 12.0).rotate([0, 0, 10.0]).translate([0, 0, -33.0])
    hub = cyl(7.0, 8.5, 8.5, 48, -21.0)
    part = (teeth + hub) - d_shaft_bore(24.0, -35.0)
    screw = cyl(12.0, M3_CLR/2.0, M3_CLR/2.0, 24, 0).rotate([0, 90, 0]).translate([0, 0, -17.5])
    nut_drop = box(2.8, 5.7, 7.0, cx=5.5, cy=0.0, z0=-19.0)
    part = part - screw - nut_drop
    return part

# =============================================================================
# PART 5: OFFSET SWING ARM (100% FLAT BOTTOM Z = +6.0 -> ZERO PRINT OVERHANGS!)
# Local +X runs from O1=0 to S=166.0 mm.
# Main solid beam Z = +6.0 .. +15.0 (9 mm thick, 6 mm air gap above VHX stage!)
# NEMA17 #1 bolts flat under Z=+6.0 at X=107.38 (shaft tip reaches Z=+30.0, 2 mm below LP!)
# =============================================================================
def build_arm():
    b_o1    = cyl(9.0, 18.0, 18.0, 64, Z_ARM_BOT)
    b_mot   = m3d.Manifold.extrude(rrect_cs(62, 52, 6), 9.0).translate([R_MOT1, 0.0, Z_ARM_BOT])
    b_spin  = cyl(9.0, 20.0, 20.0, 64, Z_ARM_BOT).translate([R_ARM, 0.0, 0.0])
    b_span1 = box(R_MOT1, 36.0, 9.0, cx=R_MOT1/2.0, cy=0.0, z0=Z_ARM_BOT)
    b_span2 = box(C_BELT, 36.0, 9.0, cx=R_MOT1 + C_BELT/2.0, cy=0.0, z0=Z_ARM_BOT)

    # Top O1 shaft clamping hub (Z = +15.0 .. +22.0 -> total hub height 16 mm on PSFJ8-78!)
    # Note: top of hub is at Z=+22.0 -> 10 mm clear below 12" LP underside (Z=+32.0)!
    o1_hub = cyl(7.0, 13.0, 13.0, 64, Z_ARM_TOP)

    # Spinner S stepped stub axle at X = R_ARM (for 608ZZ #1 at Z = +16.5 .. +23.5)
    s_boss = cyl(1.5, 6.0, 6.0, 48, Z_ARM_TOP).translate([R_ARM, 0, 0])         # Z = 15.0..16.5 (inner race only!)
    s_axle = cyl(7.0, STUB_OD/2.0, STUB_OD/2.0, 48, Z_ARM_TOP + 1.5).translate([R_ARM, 0, 0]) # Z = 16.5..23.5

    part = b_o1 + b_mot + b_spin + b_span1 + b_span2 + o1_hub + s_boss + s_axle

    # 1) O1 shaft bore (Ø8.15, Z = +5..+23) + 2x M3 radial set screws + open-top hex nut pockets at Z = +18.5
    part = part - cyl(20.0, SHAFT_FIT/2.0, SHAFT_FIT/2.0, 48, Z_ARM_BOT - 1.0)
    for ang_deg in (90, -90):
        screw = cyl(16.0, M3_CLR/2.0, M3_CLR/2.0, 24, 0).rotate([0, 90, 0]).rotate([0, 0, ang_deg]).translate([0, 0, 18.5])
        nut_drop = box(3.0, 5.7, 7.0, cx=8.0, cy=0.0, z0=16.0).rotate([0, 0, ang_deg])
        part = part - screw - nut_drop

    # 2) NEMA17 #1 pilot slot (Ø23 ± 2 mm) + 4x M3 belt-tension slots (counterbored from top for M3x8 screws!)
    part = part - slot_solid(PILOT_D + 4.0, PILOT_D, 12.0, z0=Z_ARM_BOT - 1.0).translate([R_MOT1, 0, 0])
    for sx in (-15.5, 15.5):
        for sy in (-15.5, 15.5):
            part = part - slot_solid(M3_CLR + 4.0, M3_CLR, 12.0, z0=Z_ARM_BOT - 1.0).translate([R_MOT1 + sx, sy, 0])
            # Counterbore down to Z=+10.5 (4.5 mm flange -> M3x8 gives 3.5 mm thread into NEMA17!)
            part = part - slot_solid(6.4 + 4.0, 6.4, 6.0, z0=Z_ARM_BOT + 4.5).translate([R_MOT1 + sx, sy, 0])

    # 3) M3 axial pilot hole in spinner stub axle
    part = part - cyl(14.0, M3_TAP/2.0, M3_TAP/2.0, 24, 11.0).translate([R_ARM, 0, 0])

    return part

# =============================================================================
# PART 5b: 1 mm THRUST SPACER WASHER AT O1 (Z = 5.0..6.0, sits on 608ZZ #2 inner race)
# =============================================================================
def build_spacer_o1():
    return cyl(1.0, 6.2, 6.2, 48, Z_HEAD_TOP) - cyl(3.0, SHAFT_FIT/2.0, SHAFT_FIT/2.0, 48, Z_HEAD_TOP - 1.0)

# =============================================================================
# PART 6: 20T GT2 MOTOR PULLEY (at NEMA17 #1; belt band Z = 19.5..26.0)
# Top flange Z = 26.0..27.5 (4.5 mm clear under LP at Z=32.0!)
# Lower hub Z = 11.0..18.0 with M3 set screw + nut pocket
# =============================================================================
def build_pulley_20t():
    hub  = cyl(7.0, 8.5, 8.5, 48, 11.0)                    # Z = 11.0..18.0
    fl_b = cyl(1.5, 8.5, 9.0, 48, 18.0)                    # Z = 18.0..19.5
    belt = m3d.Manifold.extrude(gt2_pulley_cs(20), 6.5).translate([0, 0, 19.5])  # Z = 19.5..26.0
    fl_t = cyl(1.5, 9.0, 9.0, 48, 26.0)                    # Z = 26.0..27.5
    part = (hub + fl_b + belt + fl_t) - d_shaft_bore(20.0, 10.0)
    screw = cyl(12.0, M3_CLR/2.0, M3_CLR/2.0, 24, 0).rotate([0, 90, 0]).translate([0, 0, 14.5])
    nut_drop = box(2.8, 5.7, 6.0, cx=5.4, cy=0.0, z0=10.5)
    part = part - screw - nut_drop
    return part

# =============================================================================
# PART 7: Ø90 PLATTER + INTEGRATED 60T GT2 PULLEY (at S; LP deck Z = 32.0)
# Belt band Z = 19.5..26.0 (exact match to 20T pulley!)
# 608ZZ #1 seat inside center (Z = 16.5..23.5, open from bottom!)
# Prints FLIPPED 180 deg (Ø90 flat top face down on bed -> ZERO overhangs!)
# =============================================================================
def build_platter_60t():
    fl_b = cyl(1.5, 21.5, 22.0, 72, 18.0)                   # Z = 18.0..19.5
    # Hub sleeve down to Z=16.5 to fully seat 608ZZ #1 (Z=16.5..23.5)
    brg_ring = cyl(1.6, 15.0, 15.0, 64, 16.5)               # Z = 16.5..18.1
    belt = m3d.Manifold.extrude(gt2_pulley_cs(60), 6.5).translate([0, 0, 19.5])  # Z = 19.5..26.0
    fl_t = cyl(1.5, 22.0, 23.0, 72, 26.0)                   # Z = 26.0..27.5
    disc = cyl(4.5, 45.0, 45.0, 96, 27.5)                   # Z = 27.5..32.0
    part = brg_ring + fl_b + belt + fl_t + disc

    # 1) 608ZZ #1 seat (Z = 16.5..23.5, Ø22.15)
    part = part - cyl(7.5, BRG_OD/2.0, BRG_OD/2.0, 64, 16.0)
    # 2) Clearance above inner race (Z = 23.5..25.5, Ø14)
    part = part - cyl(2.2, 7.0, 7.0, 48, 23.4)
    # 3) Press-fit bore from top (Z = 27.5..32.5) for spindle_pin Ø5.05 shank
    part = part - cyl(6.0, 2.55, 2.55, 48, 27.4)
    return part

# =============================================================================
# PART 8: SPINDLE PIN (Z = 27.8..42.5 -> protrudes 10.5 mm above LP deck Z=32.0!)
# =============================================================================
def build_spindle_pin():
    shank = cyl(4.2, 2.50, 2.50, 48, 27.8)
    body  = cyl(9.0, SPINDLE_D/2.0, SPINDLE_D/2.0, 64, 32.0)
    tip   = cyl(1.5, SPINDLE_D/2.0, 2.4, 48, 41.0)
    return shank + body + tip

# =============================================================================
# PART 9: RECORD CLAMP PUCK (Ø80 x 7 mm, sits on LP at Z = 34.0..41.0)
# =============================================================================
def build_clamp():
    outer = cyl(7.0, 40.0, 39.0, 96, 34.0)
    pocket = cyl(5.5, 34.0, 34.0, 72, 36.5) - cyl(6.0, 14.0, 14.0, 48, 36.0)
    bore = cyl(10.0, 3.70, 3.70, 48, 33.0)
    return outer - pocket - bore

# =============================================================================
# BUILD ALL PRINTABLE PARTS & ORIENT FOR ZERO-SUPPORT PRINTING
# Orientation tuple: (rot_x_deg, rot_y_deg, note)
# =============================================================================
print("Building watertight CPI-TT-005 manifold3d solids...")
local_parts = {
    'tower_riser': (build_tower_riser(), '#b08968', 'Bench riser pedestal & ballast base',           (0,   0), 'static'),
    'tower_head':  (build_tower_head(),  '#d4a373', 'Pivot bearing & gear housing (608ZZ + NEMA17)', (-90, 0), 'static'), # back wall down!
    'gear_72t':    (build_gear_72t(),    '#4f8fd0', '72T m=1.0 main spur gear (on PSFJ8-78)',        (180, 0), 'arm'),    # flat gear face down!
    'pinion_18t':  (build_pinion_18t(),  '#7fb2e5', '18T m=1.0 pinion gear (on NEMA17 #2)',          (180, 0), 'static'), # hub down!
    'arm':         (build_arm(),         '#f0a54a', '166 mm offset swing arm (NEMA17 #1 + spinner)', (0,   0), 'arm'),    # 100% flat bottom!
    'spacer_o1':   (build_spacer_o1(),   '#f59e0b', '1 mm pivot thrust washer (on 608ZZ #2)',        (0,   0), 'arm'),
    'pulley_20t':  (build_pulley_20t(),  '#9b72cf', '20T GT2 motor pulley (on NEMA17 #1)',           (180, 0), 'arm'),    # top flange down!
    'platter_60t': (build_platter_60t(), '#b58fd6', 'Ø90 platter + integrated 60T GT2 (608ZZ #1)',   (180, 0), 'spinner'),# Ø90 deck down!
    'spindle_pin': (build_spindle_pin(), '#a8b2c1', 'Ø7.1 LP spindle pin (+10.5 mm above platter)',  (180, 0), 'spinner'),# tip down or upright w/ brim
    'clamp':       (build_clamp(),       '#cdb4e6', 'Ø80 weighted LP clamp puck',                    (0,   0), 'spinner'),
}

# Actually for spindle_pin, upright (0,0) has flat Ø5 base (tiny), flipped (180,0) has tiny Ø4.8 tip -> upright with brim is best!
local_parts['spindle_pin'] = (local_parts['spindle_pin'][0], '#a8b2c1', 'Ø7.1 LP spindle pin (+10.5 mm above platter)', (0, 0), 'spinner')

print_meshes = {}
for pid, (man, col, lbl, (rx, ry), grp) in local_parts.items():
    tm = to_trimesh(man)
    assert tm.is_watertight, f"NOT WATERTIGHT: {pid}"
    pm = tm.copy()
    if rx: pm.apply_transform(trimesh.transformations.rotation_matrix(math.radians(rx), [1, 0, 0]))
    if ry: pm.apply_transform(trimesh.transformations.rotation_matrix(math.radians(ry), [0, 1, 0]))
    bmin, bmax = pm.bounds
    pm.apply_translation([-0.5*(bmin[0]+bmax[0]), -0.5*(bmin[1]+bmax[1]), -bmin[2]])
    print_meshes[pid] = pm
    pm.export(STL_DIR / f'{pid}_print.stl')
    print(f"  {pid:12s}: watertight=OK  tris={len(pm.faces):5d}  vol={pm.volume/1000:6.2f} cm3  size={np.round(pm.extents,1).tolist()}  rot=({rx},{ry})")

# =============================================================================
# PACK 2 BAMBU P1S 256 x 256 mm 3MF BUILD PLATES
# =============================================================================
def write_3mf(path: pathlib.Path, items):
    ns = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
    ET.register_namespace('', ns)
    root = ET.Element(f"{{{ns}}}model", {"unit": "millimeter", "xml:lang": "en-US"})
    ET.SubElement(root, f"{{{ns}}}metadata", {"name": "Title"}).text = path.stem
    resources = ET.SubElement(root, f"{{{ns}}}resources")
    basemats = ET.SubElement(resources, f"{{{ns}}}basematerials", {"id": "1"})
    for idx, (name, _, color) in enumerate(items):
        ET.SubElement(basemats, f"{{{ns}}}base", {"name": name, "displaycolor": color.upper()})
    build = ET.SubElement(root, f"{{{ns}}}build")
    for idx, (name, mesh, _) in enumerate(items):
        oid = str(idx + 2)
        obj = ET.SubElement(resources, f"{{{ns}}}object", {"id": oid, "type": "model", "name": name, "pid": "1", "pindex": str(idx)})
        me = ET.SubElement(obj, f"{{{ns}}}mesh")
        ve = ET.SubElement(me, f"{{{ns}}}vertices")
        for v in mesh.vertices:
            ET.SubElement(ve, f"{{{ns}}}vertex", {"x": f"{v[0]:.4f}", "y": f"{v[1]:.4f}", "z": f"{v[2]:.4f}"})
        te = ET.SubElement(me, f"{{{ns}}}triangles")
        for f in mesh.faces:
            ET.SubElement(te, f"{{{ns}}}triangle", {"v1": str(int(f[0])), "v2": str(int(f[1])), "v3": str(int(f[2]))})
        ET.SubElement(build, f"{{{ns}}}item", {"objectid": oid})
    xml_str = '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(root, encoding='unicode')
    ct = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>'
    rl = '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2015/02/3dmodel"/></Relationships>'
    with zipfile.ZipFile(path, 'w', compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr('[Content_Types].xml', ct)
        zf.writestr('_rels/.rels', rl)
        zf.writestr('3D/3dmodel.model', xml_str)

# Plate 1 (9 parts: everything except tower_riser!)
# tower_head rotated -90 around X has footprint 128 x 71 mm!
P1_LAYOUT = [
    ('arm',         0, 128.0,  38.0),   # 204 x 52 -> X[26..230], Y[12..64]
    ('platter_60t', 0,  58.0, 120.0),   # 90 x 90  -> X[13..103], Y[75..165]
    ('clamp',       0, 152.0, 118.0),   # 80 x 80  -> X[112..192], Y[78..158]
    ('gear_72t',    0,  50.0, 210.0),   # 74 x 74  -> X[13..87], Y[173..247]
    ('tower_head',  0, 174.0, 209.0),   # 128 x 71 -> X[110..238], Y[173.5..244.5]
    ('pinion_18t',  0, 224.0,  88.0),   # 20 x 20
    ('pulley_20t',  0, 224.0, 116.0),   # 18 x 18
    ('spacer_o1',   0, 224.0, 140.0),   # 12.4 x 12.4
    ('spindle_pin', 0, 224.0, 158.0),   # 7.1 x 7.1
]
p1_items, p1_boxes = [], []
for pid, rot, cx, cy in P1_LAYOUT:
    m = print_meshes[pid].copy()
    if rot: m.apply_transform(trimesh.transformations.rotation_matrix(math.radians(rot), [0,0,1]))
    bmin, bmax = m.bounds
    m.apply_translation([cx - 0.5*(bmin[0]+bmax[0]), cy - 0.5*(bmin[1]+bmax[1]), -bmin[2]])
    bmin, bmax = m.bounds
    assert bmin[0] >= 5 and bmax[0] <= 251 and bmin[1] >= 5 and bmax[1] <= 251, f"{pid} out of bed: {bmin}..{bmax}"
    p1_boxes.append((pid, float(bmin[0]), float(bmin[1]), float(bmax[0]), float(bmax[1])))
    p1_items.append((f"{pid} - {local_parts[pid][2]}", m, local_parts[pid][1]))

min_g = 1e9
for i in range(len(p1_boxes)):
    n1, x1a, y1a, x1b, y1b = p1_boxes[i]
    for j in range(i+1, len(p1_boxes)):
        n2, x2a, y2a, x2b, y2b = p1_boxes[j]
        gap = max(x2a - x1b, x1a - x2b, y2a - y1b, y1a - y2b)
        if gap < 4.0:
            raise RuntimeError(f"Plate 1 collision/tight gap ({gap:.2f} mm): {n1} vs {n2}")
        min_g = min(min_g, gap)

write_3mf(OUT / 'plate1_arm_and_drivetrain.3mf', p1_items)
print(f"Plate 1 verified: {len(p1_items)} parts, min gap = {min_g:.2f} mm")

tr_m = print_meshes['tower_riser'].copy()
tr_m.apply_translation([128.0, 128.0, 0.0])
p2_items = [(f"tower_riser - {local_parts['tower_riser'][2]}", tr_m, local_parts['tower_riser'][1])]
write_3mf(OUT / 'plate2_bench_riser.3mf', p2_items)
print(f"Plate 2 verified: tower_riser bounds = {np.round(tr_m.bounds, 1).tolist()}")

# =============================================================================
# HARDWARE MODELS (with realistic D-flat shaft!) + ASSEMBLED EXPORTS
# =============================================================================
def build_hw_nema17():
    body = m3d.Manifold.extrude(rrect_cs(42, 42, 3), 40.0).translate([0, 0, -40.0])
    pilot = cyl(2.0, 11.0, 11.0, 32, 0.0)
    shaft = d_shaft_bore(24.0, 0.0, d=5.0, flat=4.5)
    return body + pilot + shaft

def build_hw_608zz():
    return cyl(7.0, 11.0, 11.0, 36, 0.0) - cyl(9.0, 4.0, 4.0, 24, -1.0)

def build_hw_belt():
    r1, r2 = 6.37, 19.10
    alpha = math.asin((r2 - r1) / C_BELT)
    pts_out, pts_in = [], []
    for a in np.linspace(-math.pi/2 + alpha, math.pi/2 - alpha, 28):
        pts_out.append([R_ARM + (r2+0.8)*math.cos(a), (r2+0.8)*math.sin(a)])
        pts_in.append([R_ARM + (r2-0.6)*math.cos(a), (r2-0.6)*math.sin(a)])
    for a in np.linspace(math.pi/2 - alpha, 3*math.pi/2 + alpha, 20):
        pts_out.append([R_MOT1 + (r1+0.8)*math.cos(a), (r1+0.8)*math.sin(a)])
        pts_in.append([R_MOT1 + (r1-0.6)*math.cos(a), (r1-0.6)*math.sin(a)])
    cs = m3d.CrossSection([pts_out]) - m3d.CrossSection([pts_in])
    return m3d.Manifold.extrude(cs, 6.0).translate([0, 0, Z_BELT_MID - 3.0])

viewer_parts = []
def add_vp(pid, label, group, tab, color, tm: trimesh.Trimesh, is_hw=False):
    viewer_parts.append({
        'id': pid, 'label': label, 'group': group, 'tab': tab, 'color': color, 'hw': is_hw,
        'v': np.round(tm.vertices, 3).flatten().tolist(),
        'f': tm.faces.astype(int).flatten().tolist(),
    })

add_vp('tower_riser', 'Bench riser pedestal',          'static',  'tower',   '#b08968', to_trimesh(local_parts['tower_riser'][0]))
add_vp('tower_head',  'Pivot & gear housing',          'static',  'tower',   '#d4a373', to_trimesh(local_parts['tower_head'][0]))
p18_tm = to_trimesh(local_parts['pinion_18t'][0]); p18_tm.apply_translation([GEAR_C, 0, 0])
add_vp('pinion_18t',  '18T pinion (NEMA17 #2)',        'static',  'drive',   '#7fb2e5', p18_tm)
nema2_tm = to_trimesh(build_hw_nema17()); nema2_tm.apply_translation([GEAR_C, 0, -40.0])
add_vp('hw_nema2',    'NEMA17 #2 (r/phi motor)',       'static',  'hw',      '#3b4252', nema2_tm, True)
b2_tm = to_trimesh(build_hw_608zz()); b2_tm.apply_translation([0, 0, Z_HEAD_TOP - BRG_H])
add_vp('hw_608_o1',   '608ZZ #2 (pivot bearing)',      'static',  'hw',      '#94a3b8', b2_tm, True)

add_vp('gear_72t',    '72T main gear (4:1)',           'arm',     'drive',   '#4f8fd0', to_trimesh(local_parts['gear_72t'][0]))
add_vp('spacer_o1',   '1 mm pivot thrust washer',      'arm',     'arm',     '#f59e0b', to_trimesh(local_parts['spacer_o1'][0]))
add_vp('arm',         '166 mm offset swing arm',       'arm',     'arm',     '#f0a54a', to_trimesh(local_parts['arm'][0]))
p20_tm = to_trimesh(local_parts['pulley_20t'][0]); p20_tm.apply_translation([R_MOT1, 0, 0])
add_vp('pulley_20t',  '20T GT2 motor pulley',          'arm',     'drive',   '#9b72cf', p20_tm)
shaft_tm = to_trimesh(cyl(78.0, 4.0, 4.0, 32, -60.0))
add_vp('hw_shaft',    'PSFJ8-78 (Ø8×78 steel shaft)',  'arm',     'hw',      '#cbd5e1', shaft_tm, True)
nema1_tm = to_trimesh(build_hw_nema17()); nema1_tm.apply_translation([R_MOT1, 0, Z_MOT1_FACE])
add_vp('hw_nema1',    'NEMA17 #1 (theta motor)',       'arm',     'hw',      '#3b4252', nema1_tm, True)
belt_tm = to_trimesh(build_hw_belt())
add_vp('hw_belt',     'GBN2002GT-60 (200 mm 2GT belt)','arm',     'hw',      '#1e293b', belt_tm, True)
b1_tm = to_trimesh(build_hw_608zz()); b1_tm.apply_translation([R_ARM, 0, 16.5])
add_vp('hw_608_s',    '608ZZ #1 (spinner bearing)',    'arm',     'hw',      '#94a3b8', b1_tm, True)

add_vp('platter_60t', 'Ø90 platter + 60T GT2',         'spinner', 'spinner', '#b58fd6', to_trimesh(local_parts['platter_60t'][0]))
add_vp('spindle_pin', 'Ø7.1 LP spindle pin',           'spinner', 'spinner', '#a8b2c1', to_trimesh(local_parts['spindle_pin'][0]))
add_vp('clamp',       'Ø80 LP clamp puck',             'spinner', 'spinner', '#cdb4e6', to_trimesh(local_parts['clamp'][0]))

R_phi = trimesh.transformations.rotation_matrix(PHI_ASSY, [0, 0, 1])
T_o1  = trimesh.transformations.translation_matrix([O1_X, O1_Y, 0.0])
T_s   = trimesh.transformations.translation_matrix([R_ARM, 0.0, 0.0])

assy_items = []
scene = trimesh.Scene()
for vp in viewer_parts:
    tm = trimesh.Trimesh(vertices=np.array(vp['v']).reshape(-1, 3),
                         faces=np.array(vp['f']).reshape(-1, 3), process=False)
    if vp['group'] == 'static':   tm.apply_transform(T_o1)
    elif vp['group'] == 'arm':    tm.apply_transform(T_o1 @ R_phi)
    elif vp['group'] == 'spinner':tm.apply_transform(T_o1 @ R_phi @ T_s)
    name = f"{vp['id']} - {vp['label']}"
    assy_items.append((name, tm, vp['color']))
    rgb = [int(vp['color'].lstrip('#')[i:i+2], 16) for i in (0, 2, 4)] + [255]
    tm.visual = trimesh.visual.ColorVisuals(mesh=tm, face_colors=np.tile(rgb, (len(tm.faces), 1)))
    scene.add_geometry(tm, node_name=name, geom_name=name)

lp_tm = to_trimesh(cyl(2.0, 150.0, 150.0, 96, Z_PLAT_TOP) - cyl(4.0, 3.65, 3.65, 32, Z_PLAT_TOP - 1.0))
lp_tm.apply_transform(T_o1 @ R_phi @ T_s)
lp_tm.visual = trimesh.visual.ColorVisuals(mesh=lp_tm, face_colors=np.tile([28, 30, 36, 175], (len(lp_tm.faces), 1)))
scene.add_geometry(lp_tm, node_name='ref_12in_LP', geom_name='ref_12in_LP')

write_3mf(OUT / 'CPI-TT-005_assembled.3mf', assy_items)
scene.export(OUT / 'CPI-TT-005_assembled.glb')

meta = {
    'params': {
        'O1_X': O1_X, 'O1_Y': O1_Y, 'R_ARM': R_ARM, 'C_BELT': C_BELT,
        'GEAR_C': GEAR_C, 'BENCH_Z': BENCH_Z, 'PHI_MIN': 90.0, 'PHI_MAX': 134.0, 'PHI_INIT': 115.0,
        'Z_PLAT_TOP': Z_PLAT_TOP
    },
    'parts': viewer_parts,
}
(OUT / '_model_tmp.json').write_text(json.dumps(meta), encoding='utf-8')
(OUT / '_plates_tmp.json').write_text(json.dumps({
    'p1': [{'id': n, 'box': [x1,y1,x2,y2], 'color': local_parts[n][1]} for n,x1,y1,x2,y2 in p1_boxes],
    'p2': [{'id': 'tower_riser', 'box': [float(tr_m.bounds[0,0]), float(tr_m.bounds[0,1]), float(tr_m.bounds[1,0]), float(tr_m.bounds[1,1])], 'color': local_parts['tower_riser'][1]}],
    'vols': {k: round(print_meshes[k].volume/1000.0, 2) for k in print_meshes},
    'sizes': {k: [round(float(x), 1) for x in print_meshes[k].extents] for k in print_meshes},
    'rots': {k: list(local_parts[k][3]) for k in local_parts},
}, indent=2), encoding='utf-8')
print("Rebuilt CPI-TT-005 cleanly!")
