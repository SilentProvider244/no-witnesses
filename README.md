# No Witnesses

A quiet kill that nobody sees brings no wanted level, not even when it is a police officer. Quiet means a silenced weapon, a knife (also thrown), your hands or a grab from behind. For PengVIn, needs VISE.

- **Nobody but your target sees you:** nothing happens.
- **Someone sees you:** the game decides as always. If you silence every witness before the report goes out, it stays quiet.
- **You talk the witness round:** people need about a quarter of a minute before they call. Aim at a witness from within 8 m for a second and they duck, keep quiet and run. Or come closer without aiming: from 12 m they stop for you for ten seconds, and once you stand in front of them you can offer $250. Once every witness is quiet, it stays quiet. If they see you attack again, that is a new matter. Officers and cameras do not listen.
- **An officer fights back:** he calls it in after about six seconds, also when you have run off by then. Stop him in time and it stays quiet.
- **An officer finds a body:** he calls it in after about six seconds, and officers nearby search the place for a minute and a half. They do not know it was you: stay away and nothing happens. Stars that come from a body alone are taken back, those for something else you did meanwhile stay. Being seen there with a gun out, or right next to the body, brings stars. Stop the finder in time and it stays quiet.
- **You hide the body:** pick it up, carry it to a car, put it in the boot and shut the lid, all with the game's own buttons. Or throw it in the water. Nobody finds it there. Behind leaves an officer only sees it from close by. With the boot open, or once you take it out again, it can be found.
- **Someone sees you carry a body:** that is a crime of the game's own, and whoever sees it is a witness like any other. Silence them or talk them round before they call. An officer who sees it calls it in after about six seconds.
- **A dead officer no longer answers his radio:** units may be sent to where he died. When that brings stars although nobody saw you, and you are at least 20 m away, they are taken back and officers nearby search the place instead. This counts for a quarter of an hour. If the units go anywhere else, the game decides.
- **A security camera sees you:** the game decides as always, and breaking the camera afterwards does not help. Shoot it before and it counts for nothing.
- **You shoot loudly:** stars as always.

Walls count, and so does which way people are looking. A target that survives is a witness too, and so is one you fight openly. The mod is off in missions, cutscenes and vehicles, during a bout in a Cage Nights ring, and while you are Iron Man or the Hulk (for up to a minute after that no stars are taken back), and it never touches stars you already had.

Cameras are recognised by their model, up to 30 m away and with a clear line to you, whichever way they point. Stars The Contractor sets for a job stay.

> **This mod is designed to work on a NON-OFFICIAL port of GTA VI on PC.**
> It may be unstable or not work properly.
>
> This mod contains no files belonging to Rockstar Games, no port or files required for a port, and no bypassing of anti-piracy protections.

## Install

Download the zip from [Releases](https://github.com/SilentProvider244/no-witnesses/releases), unpack it into PengVIn's `mods` folder and switch the mod on. VISE has to be installed too.

## Settings

Under **Mods > No Witnesses**: on or off, how far officers see (50 m, other people 70% of that), whether officers find bodies, whether cameras count, whether witnesses can be threatened or bribed, whether bodies can be hidden, and a detailed log.

## Build

    ./build.sh

You need Rust. Copy `dist/no-witnesses` into PengVIn's `mods` folder and switch the mod on. `tests/run.sh` plays the rules through in a made-up world.

## Licence

GPL-3.0-or-later, see [LICENSE](LICENSE). `crates/pengvin-mod` is PengVIn's mod SDK (GPL-3.0-or-later), `crates/vise-bridge` belongs to VISE ([MIT](LICENSE-VISE.txt)). Not affiliated with or endorsed by Rockstar Games or Take-Two Interactive.
