---
applyTo: '*.ks'
---

# kOS Instructions
This file contains instructions for the kOS mod in Kerbal Space Program. 

- Ensure all kOS scripts are fully compatible with kOS 1.4 or later (the author runs 1.5.1).
- The only valid suffixes for `ETA` and `OrbitEta` are `APOAPSIS`, `PERIAPSIS`, `NEXTNODE`, and `TRANSITION`. Do not attempt to use `SECONDS` or `NEXTPATCH` as suffixes for `ETA`.
- All user defined variables should be lowercase.
- Do not clobber built-in variables. For example, do not create variables named `node`, `altitude`, `target`, or `ship`.
- Initialize variables as empty strings or with a default value to avoid unexpected behavior.
- `ALTITUDE` is never a valid suffix for `ORBIT` and should not be used as such.
- Use time warping to avoid having the player wait longer than 30 seconds for the next action to occur.
- `PRESERVE` only works inside a trigger body such as `ON ABORT`, and `RETURN` only inside a function or trigger body, never at the top level of a script. To stop a script early, put its body in a function and `RETURN` from that, or use a flag variable.
- Each line must end with a period. Never use a semicolon to end a line.
- Trig functions (`SIN`, `COS`, `ARCCOS`, `ARCTAN2`, ...) take and return degrees, not radians. There is no `EXP`, `SINH` or `COSH`; use `CONSTANT:E ^ x`.
- `NODE(time, radial, normal, prograde)`: prograde is the last argument.
- `ORBIT:PERIAPSIS` and `ORBIT:APOAPSIS` are altitudes above sea level. There is no `PERIAPSISALTITUDE` suffix.
- `POSITIONAT(x, ut)` adds x's predicted offset to its orbited body's current position. For a position relative to the body use `POSITIONAT(x, ut) - body:POSITION`, not `- POSITIONAT(body, ut)`.
- A user function without an explicit `RETURN` returns 0. End functions that report success with `RETURN success.`, not `success.`.
