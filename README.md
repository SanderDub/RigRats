# RigRats

A steer-only racing game for kids on a sim racing rig. The car drives and brakes by itself, so kids only turn the wheel. Built with Godot 4 (GDScript), Windows first.

## Run it

1. Open Godot (`C:\Tools\Godot`), choose **Import**, and pick `project.godot` in this folder.
2. Press **F5** (or the ▶ button). The wheel test screen opens.

## Wheel setup (Fanatec CSL DD)

- In FanaLab, note the wheel's rotation (SEN setting, e.g. 900°) and enter the same number on the test screen.
- Click **Find steering axis**, then turn the wheel to the right. The game picks the axis and direction itself.
- For kids, keep the base's force feedback strength low in FanaLab. The game's own soft lock and strength cap arrive in milestone M4.

## Layout

| Path | What it is |
| --- | --- |
| `scripts/wheel_input.gd` | Autoload `WheelInput`: wheel/keyboard → one steering value (-1..1) + `honk` signal, settings saved to `user://settings.cfg` |
| `scenes/wheel_test.tscn` | M0 wheel test screen: angle, game steering, raw axes, buttons |

## Roadmap

M0 setup + wheel test → M1 drive feel → M2 fun loop → M3 look and content → M4 force feedback and polish. See the product plan doc.
