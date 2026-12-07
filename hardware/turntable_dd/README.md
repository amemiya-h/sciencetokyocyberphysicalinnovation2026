# Direct-drive turntable (turntable_dd)

This is the dead-simple alternative to the belt-drive rig in `../turntable` (rev E). The stack, from the bottom up:

> **Casing** (motor face-up inside) → **UDI-S hub** on the motor shaft → **platter** (magnetic, lifts off) → **spindle** → **record** → **clamp puck**

There's no bearing, belt or shaft. The motor's own bearings carry the platter. Wobble and run-out show up in the images, and the software deals with them the same way it already deals with the hand-turned rig.

![assembly](assembly.png)

## Parts

| # | Part | Source | Print |
|---|---|---|---|
| 1 | Casing | `cad/stl/casing.stl` | PETG, deck face on the bed, no supports |
| 2 | Platter, Ø90 (UDI-S socket) | `cad/stl/platter.stl` | PETG, disk top on the bed |
| 3 | Hub, NEMA17 (UDI-S) | `cad/stl/hub.stl` | PETG, underside on the bed |
| 4 | Spindle pin, Ø7.1 with a Ø8.8 foot flange | `cad/stl/spindle_pin.stl` | PETG, upright with the flange on the bed, 100 % infill. Clearance fit, no press fit. |
| 5 | Clamp puck | `../turntable/cad/stl/clamp.stl` | Reused from rev E, about 100 g of nuts or coins in the pocket |
| 6 | Feet ×6 | `../turntable/cad/stl/foot.stl` | Reused from rev E, TPU. 4 go in the casing's corners and 2 under the pod's outer end. |
| 7 | Electronics pod | `cad/stl/pod.stl` | PETG, underside on the bed, no supports |
| 8 | Electronics cover | `cad/stl/pod_cover.stl` | PETG, top face on the bed. This is rev E's cover resized to the measured 35 mm stack. |
| — | Fit test | `cad/stl/fit_test.stl` | Print first, then tune `UDI_FIT_DEFAULT` |

**Bought:**
- The NEMA17, the M3 × 8 motor screws (×4) and the M3 × 8 self-tapping cover screws (×2) are the same as rev E.
- M3 × 10 self-tapping (×2): pod flange to casing. Add them to rev E's screw line: SUNCO stainless at MISUMI, <https://jp.misumi-ec.com/vona2/s_cate/%e3%83%8d%e3%82%b8%20m3/>. Check the lab's stock first.
- New: **6 × Ø5 × 2 mm neodymium disc magnets**, glued in. The 3 hub magnets go N face up and the 3 platter magnets go S face down (UDI-S rule).
  - MISUMI HXN series (ネオジム), φ5, L = 2: <https://jp.misumi-ec.com/vona2/detail/110300262960/>. Select D = 5, L = 2.
  - Some MISUMI neodymium lines are being discontinued because of rare-earth export restrictions, so check stock when ordering.

## Heights above the table (with the rev E feet)

| Item | Height (mm) |
|---|---|
| Casing top (UDI plate top) | 52 |
| UDI seat plane | 57 |
| Platter top | 79 |
| Record top | about 81 (rev E: 93) |
| Clamp top | about 93 |
| Electronics cover top | 65 (14 mm under the record) |

Sized for the motor in hand: a 36 mm NEMA17 body (`MOTOR_L`) and an Arduino + shield + drivers + heatsink stack 35 mm tall (`STACK_H`), with 8 mm of headroom for the motor plug's wires. Change those two numbers if the hardware changes; the casing, slot and cover follow.

## Assembly

1. Glue the magnets in with the polarity rule above.
2. Press the hub onto the D-shaft until it sits 0.5 mm above the motor's boss. To get the height right, put the motor in the casing first: the hub flange top should be 5.0 mm above the casing top. Tighten the M3 set screw on the flat, and/or use epoxy.
3. Fit the motor from below with 4 × M3 × 8 from the top, **with its connector facing −x** (towards the pod). There's only about 3 mm between the connector and the wall, so the wires have to go straight out through the 18 mm slot at the foot of that wall.
4. Spindle: with the platter off the hub, feed the pin up through the socket from underneath until its flange stops. It should slide in freely and never needs force. Then drop the platter onto the hub; the flange is now trapped (the motor shaft tip is about 1 mm below it). The pin falls out whenever the platter is lifted off, so keep the platter upright or hold the pin.
5. Fit the feet into the corner holes underneath.
6. Screw the Uno onto the pod's standoffs (same pattern as rev E) and plug the CNC shield on top. Bolt the pod's flange to the casing's −x wall with 2 × M3 × 10.
7. Feed the motor cable out through the notch at the foot of the casing and flange, along the side of the tray, and in at the cover's open end. Screw the cover on (2 × M3 × 8 through its tabs).

## Firmware

The drive ratio is now 1:1. In `../turntable/firmware/tt_firmware/tt_firmware.ino`, set `RATIO = 1`. That gives STEPS_PER_REV = 200 × 32 = 6400, or 0.056° per microstep (0.14 mm of arc at r = 146 mm). Index mode at 1° steps is unaffected.

## Not included (versus rev E)

- The electronics are in a detachable side pod instead of a tray built into the chassis. The pod's far end is about 122 mm from the axis, under the record (r = 151). The cover top is 13 mm above the casing top and 14 mm below the record.
- No home-sensor post or skid arm. The casing top has the 4 × M3 tap holes on the UDI-S 60 mm pattern, so either can be bolted on later.

## Files

- `cad/tt_dd_parts.scad`: all new parts, parametric. Set `part` to `casing`, `platter`, `hub`, `pod`, `pod_cover`, `fit_test`, `fit_test_fine` or `assembly`.
- `cad/udi.scad`: vendored copy of the in-house UDI-S standard (rev A.1). Don't edit it here.
