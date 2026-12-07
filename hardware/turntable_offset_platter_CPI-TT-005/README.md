# CPI-TT-005 (Flat-Pack Edition) — 2-DOF Bench-Mounted Offset Platter & Spinner

Zero-wait, ultra-fast-printing 2-DOF turntable rig for imaging a **12" vinyl LP (Ø300 mm, grooves `r = 54 → 153 mm`)** under a Keyence VHX microscope — built 100% from your existing inventory (**2× 34 mm NEMA 17, MISUMI `PSFJ8-78`, `GBN2002GT-60`, 2× `608ZZ`, Arduino Uno + CNC Shield V3 + 2× DRV8825**) + standard M3 screws + CA superglue + Bambu P1S PETG.

**Why Flat-Pack:** Every single part is **≤ 22 mm tall (≤ 110 layers at 0.20 mm)** with **ZERO supports** on all 15 parts! The tall tower prints flat as three 4.5 mm truss walls (**23 layers each!**) + three horizontal decks with interlocking box-joints & mortise-and-tenon tabs — printing **3× faster** with stronger vertical grain.

---

## Folder Structure

- **`01_inspect/`**
  - `CPI-TT-005_viewer.html` — Double-click 3D viewer (live `φ/r` & `θ` sliders, **▶ Play Grooves**, **Exploded View** showing every mortise joint, VHX clearance ghosts).
  - `CPI-TT-005_assembled.3mf` / `.glb` — Full color-coded assembled 3D model.
- **`02_print/`** *(4 fast low-layer Bambu P1S `256 × 256 mm` plates — all ≤ 2.2 hr!)*
  - `plate1_arm_and_drivetrain.3mf` — 8 parts | `155 cm³` | **max Z = 22.0 mm (110 layers)** | ~2.0–2.3 hr
  - `plate2_base_and_right_wall.3mf` — 2 parts (`riser_base`, `panel_right`) | `134 cm³` | **max Z = 14.0 mm (70 layers)** | ~1.2–1.5 hr
  - `plate3_back_and_left_walls.3mf` — 2 parts (`panel_back`, `panel_left`) | `127 cm³` | **max Z = 4.5 mm (23 layers!)** | ~45–60 min
  - `plate4_pivot_head_decks.3mf` — 3 parts (`head_bushing_deck`, `head_top_plate`, `head_motor_deck`) | `86 cm³` | **max Z = 20.0 mm (100 layers)** | ~1.0–1.2 hr
  - `stl/` — All 15 individual print-ready STLs grounded flat at `Z = 0`.
- **`03_assemble/`**
  - `CPI-TT-005_Assembly_and_Print_Guide.pdf` — 3-page printable manual (VHX sweep map, 4-plate layouts, exploded flat-pack views, BOM, assembly steps).
- **`04_firmware/tt_firmware_offset_platter/`**
  - `tt_firmware_offset_platter.ino` — Arduino Uno + CNC Shield V3 + 2× DRV8825 sketch (`1/32` microstepping), including synchronized spiral **`PLAY`**.
- **`05_cad_source/`**
  - `generate_cpi_tt_005_flatpack.py` — Parametric `manifold3d` generator for tolerance tweaks (`JT = 0.20` mortise clearance, `BRG_OD`, `SHAFT_FIT`, `BUSH_FIT`).

---

## Quick-Start Checklist

### 1. Print (Bambu P1S, PETG — ZERO Supports Anywhere)
- **Settings:** 0.4 mm nozzle, **0.20 mm layers** (0.16 mm optional on gears/pulleys), 3–4 walls, 25–35% gyroid.
- **Brim:** 5 mm outer brim on tiny Plate 1 parts (`spindle_pin`, `pinion_18t`, `pulley_20t`, `spacer_o1`).
- **Supports:** **OFF** on all 4 plates.

### 2. Snap-Together Flat-Pack Assembly
Follow `03_assemble/CPI-TT-005_Assembly_and_Print_Guide.pdf` (Page 3):
1. **Dry-fit tower:** Snap `head_bushing_deck`, `head_motor_deck`, and `head_top_plate` into `panel_back`, then snap `panel_left` & `panel_right` onto the box-joint fingers and deck tenons. Drop the 3-wall box into the grooved sockets in `riser_base`.
2. **Verify & glue:** Confirm `PSFJ8-78` drops freely through `608ZZ #2` → `head_bushing_deck`, then wick thin CA superglue into the mortise seams & base grooves.
3. **Motor orientations:**
   - **NEMA 17 #2 (tower, Y-axis):** `16 × 10 × 5 mm` connector facing **FRONT (`-Y`)**; `pinion_18t` hub **down**.
   - **NEMA 17 #1 (arm, X-axis):** `16 × 10 × 5 mm` connector facing **BACK (`-X`)** toward pivot `O1`.
4. **Place & weight:** Set tower on the green bench in front of `NBK VLS3040` (`O1 = (0, -220)` aligned with VHX front logo, ~10 mm air gap), add **≥500 g ballast** (or C-clamp) on front tray, and lock the VHX θ-stage ring.

### 3. Wire & Flash (Arduino Uno + CNC Shield V3 + 2× DRV8825)
- Mount Uno onto the 4× M3 standoffs on `riser_base` (USB/12V face `-X` left).
- Install **all 3 microstep jumpers (`M0`, `M1`, `M2`)** under both X and Y slots (`1/32` stepping); set `Vref ≈ 0.4–0.5 V` for the 34 mm NEMA 17s.
- **X slot** = NEMA 17 #1 (`θ` spinner, 3:1 = `19,200 µsteps/rev`) · **Y slot** = NEMA 17 #2 (`r/φ` arm, 4:1 = `25,600 µsteps/rev`).
- Flash `04_firmware/tt_firmware_offset_platter/tt_firmware_offset_platter.ino` (`115200 baud`):
```text
K 150                   # Calibrate outer LP edge under lens (r = 150 mm)
PLAY                    # Follow grooves rim (146) -> center (58 mm) @ 20 deg/s, 0.12 mm/rev
PLAY 200                # Play at real 33.3 RPM (200 deg/s)
G 100 / Y -5            # Absolute / relative radial seek (54..153 mm)
I 1 500 360 300         # Index scan (1 deg step, 300 ms settle, 500 ms dwell, 360 frames)
S / X                   # Smooth stop / immediate stop
```
