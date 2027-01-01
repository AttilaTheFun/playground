# Design Workshop

Choose **New Project → Design Workshop**, name the project and create it.
In **Content**, open either design. Shaker saves your edits in Swift files.
You can work on both designs without downloading a library or running a build.

## Size the mounting plate

1. Open **Mounting Plate** in **Part Design**. Choose **Plan (mm)** to see
   the four holes from above.
2. Change **Width** from 100 to 160 and choose **Apply**. With **Height**
   at 64 and **Hole inset** at 10, the hole centres are now 140 mm apart
   horizontally and 44 mm apart vertically. Inset measures from each edge
   to the centre of a hole.
3. Switch to **3D**. Try changing **Thickness** or **Corner radius**.
   Set **Hole diameter** to 0 for a solid plate. Use **Undo** to bring
   the holes back.

**Export STL and DXF…** saves a ZIP with a 3D triangle mesh and a flat
profile with exact arcs and circles. Choose millimetres when importing
the STL. The DXF declares its units.

## Move a component

1. Open **Signal Indicator** in **Circuit Board**. In **PCB**, drag the
   resistor **R1** in 1 mm steps. For a precise placement, choose
   **Parts → R1** and set **X** to 28 and **Y** to 7.
2. Switch to **Schematic** to see how the connector, resistor and LED
   connect. Try changing **Resistance** from 470 to 480 Ω or select
   **D1** to change the LED colour.
3. Return to **PCB**. If the editor flags a clearance issue, move the
   part or use **Undo**. Resolve any warnings to enable export.

**Export SVG, netlist and parts…** saves a ZIP containing `Board.svg`,
`Netlist.json` and `Parts.csv` for review. The editor checks geometry
and net names. Electrical simulation, manufacturing checks and Gerber
generation require separate tools.

## Keep the editable project

Keep the Swift package alongside any exports. Choose **Show Source** to
see your changes in `Sources/Designs`. For example, changing only the
plate width gives you `MountingPlate(width: 160.0)` in the `#Editor` line.

The package builds a library. With Swift 6.2 or later, run `swift test`
from the folder containing `Package.swift` to check the default dimensions.
The first build needs network access to resolve uncached dependencies.
New workshops use the Shaker release that created them.
