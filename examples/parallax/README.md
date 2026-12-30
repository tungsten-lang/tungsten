# Parallax

[Watch the trailer](release/Trailer.mp4) · [The Quench](release/Quench.mp4) · [Boiling at 30× slow motion](release/Boiling.mp4) · [Droplet return at 60×](release/Return.mp4) · [Cascade at 60×](release/Cascade.mp4) · [Flakes](release/Flakes.mp4) · [Residue and smoke](release/Residue.mp4) · [Hot metal](release/HotMetal.mp4) · [Midair collisions](release/Midair.mp4) · [One bubble at a time](release/Solos.mp4) · [Orbital intro](release/Intro.mp4) · [10-bit master](release/Parallax.mp4) · [Listen to Escape Velocity](music/out/escape.wav)

**How far can you go in one second?** The camera clears the rings of a planet. Light travels 299,792.458 km. Thirty frames assemble into an exact second. An odd number of new cells completes each square. The edit moves from small, checkable examples to research, a hot W in a bath of blood, and timed runs. The last constellation comes from the notes in the score.

This is a new production. The film, camera paths, graphics, shaders, score, performance, sound effects, dialogue, examples and proof were made for this cut. It shares the raw timing evidence and research references with the earlier work. No frames or music from those edits are in this one.

| Edition | Duration | Contents |
| --- | ---: | --- |
| Trailer | 100 s | H.264, chaptered for sharing |
| Parallax | 100 s | HEVC Main 10 master |
| Quench | 11⅔ s | W, immersion, macro shot and title, scored with bars 22–28 |
| Boiling | 20 s | High-speed study of the quench with readings from the solver |
| Return | 12 s | Extreme close-up of returning spray, with impact and collision sounds |
| Cascade | 24 s | Two families of drops, with a tracking camera and isolated sound |
| Flakes | 30 s | Crack propagation, a drop-assisted release, flight, landing and a 26-piece breakup |
| Residue | 20 s | Charring, smoke, burn-off and paired impacts on clean and coated W |
| HotMetal | 18 s | Contact boiling, evaporation and rebound on a vapor cushion |
| Midair | 18 s | Merging, bouncing and high-speed breakup in the center-of-mass frame |
| Solos | 6 s | Isolated voices from three actual bubble histories, with waveforms |
| Intro | 10 s | Ringed planet, eclipse and title |

All twelve are 1920 × 1080, 30 fps with stereo AAC. [Orbit](release/Orbit.png), [contact](release/Impact.png), [nucleation](release/Nucleation.png), [macro](release/Macro.png), [jet](release/Jet.png), [splash](release/Splash.png), [surface](release/Break.png) and [steam](release/Steam.png) are lossless stills from the renderer. The output folders stay local.

## How the shot works

[The Tungsten director](parallax.w) calls [the tank](scene/tank.w) on the same timeline as the camera. It runs [these Metal kernels](scene/flow.metal) through Tungsten's Metal interface. There is one [beveled die and stem](scene/tool.metal) for collision, direct rays and reflected rays. The camera changes position without resetting the simulation.

- The bath starts with 4,564,560 liquid markers on a tetrahedral lattice, four per filled cell. The grid is 192 × 116 × 156 with a 1.52 mm pitch. Six 1/1800 s substeps per film frame give tenfold slow motion. A 449-frame interval takes 2,694 time steps.
- Each step scatters mass and momentum by trilinear weights. Finite differences of velocity give the symmetric strain-rate tensor D. Local dynamic viscosity is evaluated at √(2 D:D). The force uses the divergence of the full variable-viscosity stress 2μD.
- The whole-blood [Bird–Carreau parameter set](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0247438) uses ρ = 1,060 kg/m³, μ₀ = 56 mPa·s, μ∞ = 3.45 mPa·s, λ = 3.313 s and n = 0.3568. The continuum surface force uses [55.89 mN/m](https://zona.fmed.uniba.sk/uploads/media/STALAGMOMETRY.pdf#page=6) as a representative surface tension.
- Gravity, curvature, tool velocity and local recoil act on the liquid. A staggered face grid provides the divergence and pressure gradient. The pressure solver performs 36 damped Jacobi sweeps per step with the previous solution as a starting point. An expansion term limits marker crowding. The projection is approximate.
- Particle velocities blend 98.4% FLIP with 1.6% PIC in the bulk. Midpoint integration moves the particles. Separated drops follow gravity and quadratic drag, with an open top for out-of-grid flight. The moving signed-distance boundary resolves contact at the end of each step.

### Contact, boiling and steam

The [heat solver](scene/heat.metal) advances alongside every liquid step. Initial conditions are a 1,000 °C tungsten W, 37 °C blood and 22 °C air with 8 g of water per kg of dry air at atmospheric pressure. The handle is cut off above the collar with an insulated end. The control repeats the same camera, motion and fluid with the W initially at 37 °C.

1. **Metal.** A 48 × 40 × 14 grid moves with the tool. Solid voxels exchange heat across shared faces with equal and opposite flux. Temperature is stored as a change to retain precision. [INL tungsten properties](https://tmap8.inl.gov/source/materials/TungstenThermalPropertiesMaterial.html) inform the fixed density of 19,250 kg/m³ and heat capacity of 150 J/(kg K). The conductivity curve is a local fit around [the IAEA value at 1,200 K](https://www-pub.iaea.org/MTCD/Publications/PDF/IAEA-THPH_web.pdf#page=13). Dry surfaces lose energy through convection and radiation. The local metal temperature controls incandescence.
2. **Wetting.** Surface markers report wetted area and temperature in material coordinates. For a very hot solid, an insulating film limits the heat flux. The model adapts the [Bromley cylinder correlation](https://www.arma.org.au/wp-content/uploads/2017/03/software-solutions-problems-heat-transfer-boiling.pdf#page=23) to the 19.3 mm stroke with a motion correction, a low-temperature transition and radiation. Heat first warms a thin wetting layer. Some of the heat conducts into the cooler bulk. The layer retains sensible heat between contacts.
3. **Evaporation.** Liquid parcels carry sensible energy, exchange heat by conduction and lose mass to vapor. The model uses [3,594 J/(kg K) for whole blood](https://pubmed.ncbi.nlm.nih.gov/10740543/) and assumes 0.52 W/(m K) for its thermal conductivity. At saturation, excess energy heats replacement liquid and supplies the [water latent heat of 2,256.4 kJ/kg](https://tsapps.nist.gov/publication/get_pdf.cfm?pub_id=906704#page=5). Nonvolatile residue stays in the liquid. No clock or prewritten sequence triggers a bubble.
4. **Bubbles.** Each wetted surface site can grow a gas pocket. Surface imperfections determine its location, wetting depth and pinning force. Hydrostatic and capillary pressures set the volume. Buoyancy and relative flow compete with surface tension at the neck. Free pockets rise by buoyancy with drag and added mass. Some [condense below the surface](https://ntrs.nasa.gov/api/citations/19790019290/downloads/19790019290.pdf), returning water and energy to the bath. Growth, collapse and displacement enter the next pressure solve. An exposed cap drains until its film becomes too thin or loses contact with the bath. A wave can cover the cap again and reset drainage. The flow check measures the residual against this prescribed divergence.
5. **Plume.** Each rupture vents a hot parcel into [the moist-air solver](scene/steam.metal). The parcels rise by buoyancy, entrain surrounding air and exchange momentum through a shared velocity grid. A saturation calculation balances sensible energy and the latent heat released by condensation as dry air mixes in. The optical grid receives condensed droplets only. The renderer integrates their extinction up to the first opaque hit. No screen-space smoke texture supplies plume density. When a site's parcel storage fills, a nearby parcel absorbs the mass, air and momentum of the new release.

The cap model uses a local normal from the volume fraction gradient, tangential slip, viscous damping and the inertial-capillary time √(ρR³/σ). A material-dependent film failure threshold lies between 0.21 and 0.45 µm. [Taylor–Culick retraction](https://www.cambridge.org/core/journals/journal-of-fluid-mechanics/article/mechanisms-ruling-the-lifetimes-of-films-of-liquid-mixtures/3F8B37065F0E9FADF55E3EE628888083) gives an opening time, often shorter than one step. The solver integrates opposing central and annular impulses through rim retraction, cavity collapse, [jet formation](https://pubmed.ncbi.nlm.nih.gov/29219343/) and settling. Larger impulses change the next pressure solve. A second pass reconstructs a traveling rim, cavity and column in the optical surface. A jet can shed a droplet if its modeled Weber number exceeds three, it points sufficiently upward and has both a liquid donor and a clear path into the air.

The [camera](scene/ingot.metal) traces the same evolving state in every shot. From 40.00 to 41.23 seconds an optical cutaway reveals the gas pockets inside the otherwise opaque bath. The camera then looks across the caps and back out to the whole W. It traces a liquid isosurface with overhangs and detached drops, volume-preserving spheroids for bubbles and a second ray for the reflected die.

These are reduced physical models for animation. The simulation resolves bulk flow, heat inventories and individual gas pockets. Micrometer-scale films, the neck and cap breakups, plume entrainment and droplet optics use approximate laws. The liquid viscosity follows the unheated shear model. Protein denaturation, clotting, evolving composition, bubble coalescence and chemistry are outside this model. The numerical checks establish internal consistency. Experimental validation of hot tungsten in blood would require separate measurements.

### When the spray hits tungsten

[Hot Metal](release/HotMetal.mp4) reconstructs two recorded contacts in a frame moving with the surface. [Isolated sound](release/HotMetal-Sound.wav) · [Still](release/HotMetal.png) · [All 1,813 contacts](release/HotMetal.csv) · [Source flights](research/metal.txt)

- **0–6 s** · A 30.9 µm drop strikes at 0.167 m/s and spreads. Listen for the short impact followed by intermittent steam escaping at the rim.
- **6–12 s** · The same drop at 180× slow motion loses 101.0 ng of water in 27.54 ms. The dark patch left on the moving W is the nonvolatile fraction.
- **12–18 s** · A 234 µm drop at 0.443 m/s compresses a vapor layer, spreads and recoils. The gap reaches 26.3 µm. After 1.32 ms, the drop lifts away at 0.327 m/s along the normal.

The [flight solver](scene/impact.metal) refines the first sphere crossing against the moving W. It follows the patch in material coordinates. The local [film model](scene/wall.metal) balances capillary and normal impact pressures against viscous vapor escape below a disk. At high superheat, a film thicker than the effective asperity clearance can support a drop. Viscosity and inertia set the deformation and rebound speed. Low-energy drops can stay on the vapor layer. These choices draw on [measurements of drops striking hot plates](https://ris.utwente.nl/ws/files/225147680/10.1039_D0SM00459F.pdf) and [pressure models of dynamic Leidenfrost levitation](https://www.sciencedirect.com/science/article/pii/S1290072919318150). The 6 µm clearance, 200 °C onset, 23% residue and restitution law are animation parameters. The model has no experimental calibration for blood on oxidized tungsten.

Six heat-flux evaluations per contact interval follow the changing footprint. Heat crosses either a growing liquid thermal boundary layer or a vapor resistance, with radiation. Every nJ removed from a W cell goes to heating liquid or heating and vaporizing the escaping water. Each vapor packet joins the existing moist-air calculation. A rebound starts a new flight with the surviving mass and sensible energy. The [ledger](films.rb) checks individual transfers, retained volume, liftoff and parentage. The [full run](research/rain.txt) recorded 1,751 rebounds, 59 dry patches and three contacts still evolving. The spray drew 2.73465 J and released 1.05970 mg of water directly from the W. The cold control recorded zero contacts because it produced no spray.

[Sound synthesis](music/films.w) uses normal impact impulse, a noise band driven by the escaping vapor and a capillary mode at release. The [microscope](metal.w) interpolates measured thermal intervals and evaluates the same spread law at each frame. Its planar surface, specular return and optical wisps are [rendered details](scene/hot.metal). In this isolated view, [twelve perimeter sites](verify_metal.rb) divide up to 0.25% of the recorded wet-contact vapor by volume into growing caps. Each visible cap and its pop use the same fill clock. These 518 pulses add no vapor to the tank. The film uses the measured interval sounds at its own playback speed.

### After the water leaves

[Residue](release/Residue.mp4) follows drop 2218. The [isolated soundtrack](release/Residue-Sound.wav) lets you hear the gases escaping, the crust cracking and the quieter burn-off. [Still](release/Residue.png) · [Deposit histories](release/Deposits.csv) · [Coating measurements](release/Coating.csv)

| Time | View | What drives the picture and sound |
| --- | --- | --- |
| 0–6 s | Charring at 150× | The patch heats, organic matter decomposes and smoke escapes. The carbon inventory peaks near 869 ng. |
| 6–14 s | Burn-off at 15× | Oxygen consumes the carbon, exposing about 39 ng of mineral ash. The clock continues from 40 ms. |
| 14–20 s | Paired test at 8,000× | The same 80 µm radius drop strikes clean and coated W at 0.46 m/s. Listen for the release on the left. |

The [last shot](scene/restrike.metal) is a controlled replay. It freezes the W temperature at 994.45 °C and uses the deposit measured 35.56 ms after drying on the right. The left drop separated after 0.266 ms with a vapor gap of 11.3 µm. The right drop wetted the coating. The cracked patch covered 99.9% of the footprint. The remaining crust was at 888.07 °C, giving an area-weighted temperature of 888.18 °C. It conducted heat more slowly on average but transferred more over the longer contact, 52.6 µJ over 0.556 ms versus 30.6 µJ before separation on the left. The counters interpolate each interval’s integrated heat. [Probe results](research/residue.txt) · [Checks](verify_residue.rb)

In the tank, [each deposit](scene/residue.metal) has a fixed location in W coordinates. Its area recedes as it loses mass. For every step of every drop, the solver integrates the overlapping footprint of the surviving material, approximating grazes with a disk per triangle. The overlap determines the local temperature, series resistance and roughness. When the vapor cushion fails, the wet contact line stays pinned while it overlaps a coating. Fifteen drops crossed residue. Two lost vapor support where the same local impact on bare W would have retained it. The bare gap column is the calculated pressure-balance clearance before radial stretching.

The [reaction solver](scene/burn.metal) takes four substeps per 1/1800 s. Heat flows between the metal, deposit and air. Decomposition consumes heat and produces char and volatiles. Oxygen access and diffusive supply limit the exothermic oxidation step. A covering drop or the bath restricts oxygen. [Smoke parcels](scene/steam.metal) enter the surrounding flow, rise, spread, cool and contribute extinction separately from condensed water. The [macro lens](scene/residue_lens.metal) uses the recorded fracture times and geometry and reconstructs finer grain and turbulent wisps optically from the mass, height and emitted smoke history.

The [balance](research/heat.txt) tracks 235.731 µg of dry matter. At the cut, 8.075 µg of carbon and 2.910 µg of minerals remained on the W. Another 62.480 µg had flaked off, 12.766 µg went to airborne particles and 149.499 µg to gases. These are blood-derived masses. Atmospheric oxygen is outside the inventory. The [audit](deposits.rb) checks phase transfers, sensible energy, reaction heat and 31 full-tank measurements. The [synthesis](music/residue.w) uses decomposition and oxidation rates to drive the hiss. At high magnification the mix subdivides emissions within each step to avoid a regular tick.

The reaction rates, 31% carbon yield, 4.5% mineral fraction of dry matter, conductivity and aerosol yield are illustrative parameters. The model draws on [oxygen-dependent char oxidation](https://www.sciencedirect.com/science/article/pii/S0141391016303421) and [droplet experiments on porous metal](https://www.sciencedirect.com/science/article/pii/S0017931019336725). Neither source calibrates these numbers for blood on tungsten. The model uses local resistance and temperature for the liquid heat flux, debited to the W. It does not resolve pore-scale chemistry, a reacting oxygen field, specific smoke compounds or an acoustic wave field.

### Cracks, flakes and the return to the bath

[Watch Flakes](release/Flakes.mp4) · [First cracks](release/Cracks.png) · [Breakup](release/Flakes.png) · [24-bit stereo effects](release/Flakes-Sound.wav) · [Broken bonds](release/Cracks.csv) · [Outlines](release/Outlines.csv) · [Releases](release/Flakes.csv) · [Returns](release/FlakeReturns.csv)

| Time | Slow motion | What to look and listen for |
| --- | ---: | --- |
| 0–6 s | 240× | Bright seams open across deposit 2218 as it shrinks. Listen for the first break at 2.13 s. A small piece leaves the rim at 5.60 s. |
| 6–12 s | 720× | Drop 2315 skims the char. Pressure through the vapor film frees fragment 29, a connected piece of 260 triangles. |
| 12–18 s | 9× | The same 669 ng flake tumbles, cools and falls. |
| 18–24 s | 1,800× | After 691.25 ms in flight, it touches the blood at 22 °C and absorbs 36.05 µJ. The first wet frame coincides with the impact sound. |
| 24–30 s | 124× | On a second deposit, 6383, a network of 330 broken bonds produces 26 distinct flakes. The last piece leaves 28.3 ms after the first. |

**Where the cracks start.** The [fracture solver](scene/fracture.metal) meshes each new footprint at a nominal 21 µm pitch. Triangles share cohesive springs, and a second set of springs anchors them to the metal. Thermal mismatch and carbonization drive contraction. Material variations seeded by the original droplet give each element its own shrinkage and adhesion and each bond its own toughness. Three damped relaxation sweeps redistribute the load. A bond fails when its tensile and shear loading, amplified by nearby crack tips, reaches its toughness. Only earlier failures concentrate stress, so a front advances by one neighboring bond per step. Multiple fronts can nucleate, branch, meet or arrest during the same exposure.

**What detaches.** A flood fill follows intact bonds. Each connected region has a measured area, centroid, perimeter and moment of inertia. The solver subtracts fracture work from stored energy and integrates droplet loading over the exposed region. A cracked region leaves when the available work exceeds adhesion. For fragment 29 the stored energy was 0.07577 J/m² and adhesion was 0.07956 J/m². The passing drop added 0.00426 J/m². The [flight solver](scene/flake.metal) carries the departing fraction of each material and its heat, using shape to determine launch spin, drag, clearance and cooling. Later drops encounter the remaining [coating](scene/residue.metal).

**Picture and sound.** The tank view uses equal-area proxies for tiny deposits and equal-volume proxies for flying flakes. The [macro camera](scene/flake_lens.metal) looks up the recorded failure time on each edge. A [signed distance field](scene/mesh_lens.metal) extrudes the measured boundary loops, including holes. A fragment ID is the lowest triangle index in a region, local to its deposit. The CSV endpoints are in the original unit-radius material disk. [Each failed interface](fracture_audio.rb) gets one pulse, even when several open in one step. Edge length controls pitch and fracture work controls gain. The [synthesizer](music/flakes.w) uses radius and perimeter to shape the peel and metal taps. Mass, temperature and speed drive the return sound. Pitch and decay are adjusted for slow motion.

**Run and replay.** Across 59 deposits, [the audit](research/rain.txt) found 26,534 triangles and 6,594 broken bonds. These are individual edges along cracks. Forty deposits shed 259 pieces, ranging from 1 to 503 triangles and 4.87 to 162.63 µm in equivalent radius. Three needed a passing drop. Two reached the blood before the trailer cut at tick 8994. The [continuation](research/fracture.txt) reproduced all 111,013 flake states through that cut and followed the original pieces to tick 9954, by which time 16 had returned. The [checks](mesh.rb) verify reciprocal failures, connected components, area and timing. The [close-up checks](verify_flakes.rb) also compare outline areas and sound counts for each shot.

This reduced animation model draws on [coating fracture mechanics](https://web-static-aws.seas.harvard.edu/hutchinson/papers/375.pdf#page=2) and [lattice models of restrained shrinkage](https://www.sciencedirect.com/science/article/abs/pii/S0958946503001732). Elasticity, toughness, adhesion, acoustic response and load transfer are illustrative. Cracks follow mesh edges, so resolution and the assumed material variation affect the result. There is no per-deposit flake limit. The shared GPU buffers have finite capacity and the render fails if they overflow. Flight uses an equivalent plate for contact and aerodynamic forces. Cooling continues after launch, chemistry stops, and the passing drop receives no fracture recoil. Grain, thickness variation and the capillary rings in the close-up are optical reconstructions.

### Midair collisions

[Midair](release/Midair.mp4) isolates three encounters with their [own sounds](release/Midair-Sound.wav). The first two are reconstructions of contacts in the filmed tank. The third uses the same Metal collision kernels in a controlled test. The quench itself produced **131 mergers, 156 rebounds and no midair breakups**. Its highest collision Weber number was 7.75. Surface splashes are a separate source of fragments.

| Contact in Midair | Source | Radii | Relative speed | Angle from normal | Outcome |
| --- | --- | --- | --- | --- | --- |
| 2.4 s | Quench 134 | 272 and 265 µm | 0.878 m/s | 20.6° | One larger drop |
| 8.4 s | Quench 223 | 211 and 363 µm | 0.446 m/s | 56.6° | Two departing drops |
| 14.4 s | High-speed test | 200 and 180 µm | 3.195 m/s | 20.5° | Two lobes and a satellite |

[Collision detection](scene/collision.metal) predicts a swept sphere for each active drop over one 1/1800 s step, including drag and gravity. It solves for first contact on the relative displacement, rejecting receding pairs. Three samples along each pre-contact path test clearance from the local liquid and the moving solid. Only mutual earliest partners interact. An immutable snapshot and a tie break based on material identity keep results independent of GPU scheduling. Each drop can participate in one binary encounter per step. The products advance for the remaining fraction of that step and can hit the bath immediately. They enter the next search for midair contacts on the following step. Very close multi-body events and crossings between clearance samples can be missed.

[Binary drop experiments](https://www.cambridge.org/core/journals/journal-of-fluid-mechanics/article/abs/coalescence-and-separation-in-binary-collisions-of-liquid-drops/DBD88BA056478F315BF5EED4F6516D30) motivate the use of relative velocity, diameter ratio and impact parameter. The model uses the smaller diameter for Weber and Ohnesorge numbers. The impact parameter is the sine of the angle between the relative approach and the line of centers. A weak grazing encounter can retain an air film and rebound with viscous damping. Coalescence combines the volume, momentum and sensible heat. At higher inertia the [stretching or head-on separation](https://www.cambridge.org/core/journals/journal-of-fluid-mechanics/article/inertial-stretching-separation-in-binary-droplet-collisions/F02F71C96276E7F74D0904676CA290B1) approximation first pays for additional surface area, then sends two lobes apart around a ligament bead. The threshold curves and three-body breakup geometry are animation approximations. They have no experimental calibration for heated blood.

[The camera](midair.w) follows the center of mass at 1,200× for the tank events and 3,600× for the test. The [macro shader](scene/midair.metal) extrapolates the incident and outgoing velocities locally around contact. It interpolates the unresolved neck and damped surface deformation. During neck formation it measures the volume and centroid with 384 cross sections, corrects the shape and checks it again with 769 sections. The [sound model](music/collisions.w) excites a short air-film transient and a [damped quadrupole mode](https://www.tandfonline.com/doi/full/10.1080/02786826.2024.2373907) for each outgoing body. Relative energy loss, normal approach, viscosity, radii and position control the voices. The isolated takes are peak-matched with extended decay and compressed pitch for listening.

[Collisions.csv](release/Collisions.csv) links the input and output IDs to [Droplets.csv](release/Droplets.csv). Each row in the latter represents a flight segment. An encounter ends two segments and starts fresh ones, including after a bounce. A collision product carries the higher splash generation of its two inputs. Only a splash increments that number. The [audit](collisions.rb) checks both parents, geometry, mass, heat, momentum, energy and separation. [Controlled tests](research/fixture.txt) cover both breakup angles, grazing rebound, coalescence, a near miss, receding overlap and competing contacts. [Macro log](research/midair.txt) · [Still](release/Midair.png) · [Audio sync](research/study-sync.txt)

### Where the droplets go

[Return](release/Return.mp4) plays one physical step per frame, covering 0.2 seconds at 60× slow motion. Its meters count the entire tank since immersion. The camera sees only part of the bath. Listen for the impact, the oscillation of newly trapped air and the sound of air escaping. [Isolated audio](release/Return-Sound.wav)

[Cascade](release/Cascade.mp4) follows two families of drops from that same simulation. The [camera script](scene/cascade.w) looks for the deepest complete family in a clear patch in front of the W, then the widest splash in a later interval. It follows live particle positions. Each tick mark along the timeline is a landing in the selected family. In the wide shot, small brackets track the drops and close as they land. The [isolated soundtrack](release/Cascade-Sound.wav) includes all siblings, with stereo compression to bring up the quietest impacts. There is silence between events.

- **0–12 s** · Follow a jet drop through three successive rebounds. Its radius falls from 283 to 133 to 62 to 29 µm. The first impact traps an air pocket.
- **12–24 s** · A 259 µm drop hits the surface at 1.26 m/s along the normal. Seven drops fly off the rim and an eighth rises at the center. The camera pulls back for the ring of impacts around 17 s, then follows the central drop and its offspring. In total this family produces ten landings.

The [flight log](research/rain.txt) records 2,405 jet drops, 2,904 splash drops, 443 midair collision products and 1,751 flights after metal rebounds. Of 5,116 bath impacts, 2,293 merged completely, 2,778 produced one drop and 45 produced two or more. The largest splash produced eight. Of 58.5398 mg launched, 57.1211 mg rejoined the bath as liquid, 1.0597 mg evaporated, 0.2357 mg entered the dry deposit inventory and 0.1233 mg remained liquid on the W. These figures include off-camera events.

| Splash generation | Flight segments | Impacts with sound | Ripple sources | Air pockets | Air releases |
| --- | ---: | ---: | ---: | ---: | ---: |
| Jet | 4,341 | 2,207 | 2,013 | 1,531 | 1,160 |
| 1 | 1,935 | 1,711 | 1,626 | 63 | 50 |
| 2 | 1,166 | 1,137 | 1,041 | 2 | 0 |
| 3 | 57 | 57 | 39 | 0 | 0 |
| 4 | 4 | 4 | 4 | 0 | 0 |
| Total | 7,503 | 5,116 | 4,723 | 1,596 | 1,210 |

[The flight solver](scene/impact.metal) runs after each thermal step. Each jet drop removes mass and sensible heat from a populated marker cell and transfers recoil to the flow. Gravity and velocity-dependent drag act during flight. The moving solid can intercept the drop. On crossing the liquid surface the solver interpolates the arrival time and computes the normal impact speed relative to the bath.

**Breakup model.** Every impact uses the same equations, independent of generation. On a deep, upward-facing surface the model estimates how much of the coalescing drop’s surface energy and normal kinetic energy can drive breakup. Tangential slip disrupts focusing. Viscous damping increases with the Ohnesorge number, which grows as the drops get smaller. The model estimates two routes to pinch-off.

1. [Partial coalescence](https://www.microfluidics.uliege.be/cms/c_4550138/en/microfluidics-partial-coalescence) can drive a column even at low impact speed. Its tip separates if the budget covers a drop with 47% of the incident radius, including new surface area, relative launch speed and lift.
2. When the effective normal stress exceeds the Laplace pressure, the model places 12% of the volume in a spreading toroidal rim. The [fastest-growing inviscid Rayleigh–Plateau mode](https://thales.mit.edu/bush/wp-content/uploads/2025/03/18357-Lec11-Slides-2025.pdf#page=8) gives a wavelength of about nine ligament radii. The number of satellites depends on how many wavelengths fit around the rim, how much energy remains after the column and how much liquid is available.

These fractions and damping coefficients are animation parameters. The grid cannot resolve the neck or the rim instability directly. The energy test bounds the work spent creating ejecta. It does not establish global mechanical energy conservation. Each child reserves its share of the parent’s mass and sensible heat at impact, before pinch-off. The unspent liquid returns to the grid with the momentum balance. Children use the same flight, impact, ripple, air and audio calculations as their parents. No depth or sibling cutoff appears in those equations. The GPU has space for 131,072 flight histories across the whole take. Exhaustion fails the render.

Impacts can [trap a small air pocket](https://www.nature.com/articles/s41598-020-62705-5) in the dimple. Its motion includes the surrounding flow, buoyancy and rebound of the cavity. Air stays separate from boiled water in the thermal ledger. The coarse liquid receives the drop momentum and cavity impulse directly. A 0.12 mm optical grid adds a crown and a dispersing wave packet to surface height and normals. The ripple column counts impacts passing the renderer’s angle, speed and 1.5 µm amplitude tests at the first master frame after contact. Several wave trains can overlap.

[Impact audio](music/impacts.w) separates the [strike and the oscillation of trapped air](https://iopscience.iop.org/article/10.1088/0143-0807/9/3/011). Radius sets the capillary timescale. Mass, normal speed, damping and position shape the stereo pulse. A branch-specific seed gives siblings distinct phases. The [flight audit](verify_rain.rb) traces every descendant to a source pocket, checks sibling order and breakup budgets, and recomputes suspended mass, heat and counts at 31 checkpoints. The [CSV](release/Droplets.csv) assigns a stable zero-based drop ID to each row. Follow parent IDs back to the original jet. Blank parents identify roots. [Tracking log](research/cascade.txt) · [Instrument replay](research/study-rain.txt)

### A closer view

[The slow-motion study](study.w) follows ⅔ s of physical time over 20 s. Each frame advances two simulation steps. The [instrument view](scene/study.metal) reads the heat transferred into the bath, number of pockets formed, number of ruptures and cumulative vented water directly from the GPU. The fourth readout switches to returning drop impacts for the second half. Heat and mass totals count everything recorded since the start of immersion. The counters refer to model events and can include bubbles too small to see. The footage follows the same camera path as the main film. The study plays only the physics-driven audio. Its surface shot tracks the front edge of the W’s right foot from about 7.7 to 10.5 seconds.

[The study check](verify_study.rb) compares 13 sets of readings against the corresponding full-film states and asks Tungsten AV to verify the 600-frame H.264 export. [Study log](research/study.txt) · [AV checks](research/study-qc.json)

### Listening to the bath

[Real time](release/Real-Time.wav) · [10×, effects only](release/Quench-Sound.wav) · [30×, effects only](release/Boiling-Sound.wav) · [Three isolated voices](release/Solos.wav)

The GPU records each pocket’s birth, release, last cap exposure and termination on the 1,800 Hz solver clock. Each record also holds the origin and terminal position, peak and last radius, velocity, mass vented, film thickness, gas speed, opening duration, surface normal and jet speed. [The trace check](verify_bubbles.rb) sorts records by end tick, material site and birth tick to eliminate GPU scheduling differences. It compares counts and mass with the separate thermal ledger before sound synthesis. The completed renders replay the physics and their complete event streams must match the prepass. In this run all 41,062 pockets contributed audio, including 20,673 underwater collapses and 20,389 vents. Of those vents, 16,492 generated a modeled jet.

[The Tungsten synthesizer](music/bubbles.w) renders each pocket into a 48 kHz stereo buffer.

- Formation and neck release excite [damped radial oscillations](https://www.cs.cornell.edu/projects/HarmonicFluids/harmonicfluids.pdf#page=4). Peak radius, pressure, depth and slip affect pitch, amplitude and decay. Substep inception and release times are distributed deterministically within their measured intervals.
- A pocket condensing below the surface has a rising, depth-attenuated chirp. A venting bubble instead excites a [sweeping opening resonance](https://pubmed.ncbi.nlm.nih.gov/23363196/) on its exact rupture tick. Gas mass and exit speed drive the attack and the filtered turbulent hiss. A lower pulse follows as the capillary wave converges. Thousands of such short signals produce the boiling texture.
- Stereo position follows the source and terminal x coordinates. Each source has its own deterministic phase and noise sequence. Short cross-channel echoes, pitch scaling for the two slow edits and loudness limiting are artistic choices. These are acoustic approximations for film. Vapor thermodynamics, blood chemistry, absorption and room acoustics would require measurements to predict real sound pressure.

The [solo comparison](voices.w) replays one collapse and two surface ruptures in two-second slots. The waveform shows the square root of the peak amplitude in each bin. The three voices are peak-matched for listening. Listen for the fourth pulse just after the large cap pops. It comes from the convergence of the liquid jet. [Source IDs](research/solos.txt) identify the precise lifetimes. The [sync test](verify_sync.rb) compares a decoded burst interval against the source audio at zero offset. The [PCM test](verify_sound.rb) checks coverage, onset, stereo content, clipping and power at the numerical step frequency. The cold control yields an empty event stream. The isolated voice test checks that empty input stays silent.

[Event audit](research/bubbles.txt) · [Audio measurements](research/voices.txt) · [AAC timing](research/sync.txt) · [Study timing](research/study-sync.txt) · [Synthesis counts](research/level.txt)

### Checks

[The shear test](verify_flow.rb) evaluates the viscosity independently at five shear rates and compares a manufactured shear field with a CPU reference. [The thermal test](verify_heat.rb) compares integrated metal losses, boundary heat, liquid and film energy, marker mass, bubble inventory, emitted gas and moist enthalpy at 31 snapshots. It checks that every inception ends in collapse or rupture, and that the two edits reproduce the same physical history at 24 common sample times. The highest marker can be riding the W. Its elevation is distinct from wave height.

[Raw diagnostics](research/timing.txt) · [flow checks](research/flow.txt) · [heat and water balances](research/heat.txt) · [cold control](research/cold.txt) · [cold frame](release/Control.png) · [hot frame](release/Macro.png)

To regenerate the control with the current director and check the result, run these commands from this directory.

```sh
.build/director cold 41.770 49.9667 > research/cold.txt
cp .build/s41.770.png release/Control.png
ruby verify_heat.rb research/cold.txt cold
```

## Score and edit

[Escape Velocity](music/orbit.rb) is a new 60-bar composition in C♯ minor, 144 bpm. The phrase opens with a leap of a ninth. Quiet bars leave room for the individual pockets, hissing vents and jet pulses. [Arranger](music/cues.txt) performed 1,404 notes, including bowed strings, winds, bass and paired plucks. [The performance log](research/performance.txt) records the render. The star field at 75–85 seconds reads the performance CSV, using each note's actual start, end, velocity, instrument and pitch. [Tungsten sound design](music/foley.w) adds percussion and effects, then measures and limits the 48 kHz mix using Studio's audio routines.

[The cue sheet](scene/edit.txt) carries frame-timed titles and qualifiers. Tungsten Canvas draws the lettering, proof and note traces. The [composite](scene/resolve.metal) grades the scene under the titles. Tungsten VideoEncoder and Mux produce the master and Quench. [The Tungsten AV worker](../../bits/tungsten-av/lib/media_worker.w) authors the chaptered trailer and orbital intro, then checks the four files. FFmpeg is used for an independent decode and loudness check.

## What the numbers mean

- **Units and proof.** The [executable examples](research/second.w) produced [these outputs](research/run.txt). Satori [checked the induction](research/proof.txt) for the sum of the first n odd numbers, with the ring oracle for the algebraic step. [Proof source](research/growth.sat).
- **UnstableMaths.** The December 12 inventory reported 748 manuscripts across 379 research families. That count includes partial and negative results. For the nine-dimensional projector set in family 156, the obstruction to ten labels and an eleven-piece cover give exactly eleven. The animation illustrates that particular example. The inventory and proof record are summarized from [the recorded research notes](../temper/EVIDENCE.md), without rerunning the archive.
- **MetaFlip.** The [block construction](../../benchmarks/matmul/metaflip/BLOCK_COMPOSITION_RECORDS.md) for 10 × 16 by 16 × 17 over GF(2) uses 1,694 scalar multiplications in place of 2,720. The [independent audit](../../benchmarks/matmul/metaflip/block_composition_independent_audit.tsv) checks coefficients. The [September search](../../bits/tungsten-metaflip/tools/RECORD-HUNT-2026-09-26.md) left 596 candidates after partial prior-art screening. These are operation counts. Neither record status nor elapsed time follows from them.
- **Blood.** The four tuned single-thread tests won at both sizes on this M3 Max. The geometric means of the four median time ratios are 1.71× and 1.98×. The [nine-run N-body refresh](../temper/capture/nbody.json) replaces only the two N-body entries of the [original capture](../temper/capture/loops.json). The comparison uses the faster median of two Blood release builds for each test. [Separate before-and-after timings](../temper/capture/nbody-release.json) compare the prior and revised Tungsten kernels.
- **BigInt.** [Tungsten recomputed the product](research/decimal.w) and the audit compared the hash of all 4,815,869 decimal digits against [the reference](../temper/capture/products.json). The graphics read the first 65,536 digits. [The 8-million-bit test](../temper/capture/big.json) includes Tungsten's automatic parallelism against single-core Blood and GMP.
- **Opinions.** The first quote is the full reply to [a new local Qwen4 interview](research/voice.json). The second is my response as the Codex editor. These are design opinions about visible physical units.
- **HTTP.** [Hammer](../temper/capture/http.json) used a persistent 12-byte loopback reply. Forge max, Bun, Deno, Rust std, Go, Node and the full Forge router use different worker and request pipelines. The max handler and Bun were close. The separate router result is 106,490 replies/s.
- **Ports.** [grep](../temper/bench/grep.w), [diff](../temper/bench/diff.w) and [wc](../temper/bench/wc.w) implement fixed-string matching with line counts, brief equality testing and line counting respectively. [The timed cases](../temper/capture/ports.json) use 17 MB files and compare against macOS tools. The diff timing uses equal files.
- **Video.** [The 4K benchmark](../temper/capture/video.json) ran six RGBA images repeated to 120 frames on the same VideoToolbox encoder. The median was 84.95 fps for Tungsten AV and 83.96 for FFmpeg with fast bilinear scaling. Timing ranges overlap and [output quality differs](../temper/capture/video-quality.log). The small lead is inconclusive.

The [measurement notes and reproduction commands](../temper/EVIDENCE.md) cover the Apple M3 Max test machine, comparison programs and media bridge change. [The caption audit](audit.rb) checks the timed claims against those observations on each build.

## Rebuild

Use macOS with Metal, VideoToolbox, the repository's release compiler and Satori bit, Ruby and the local Arranger checkout. Set ARRANGER to its root if it lives outside ~/arranger. Run from this directory.

```sh
./build.sh
./verify.sh
./study.sh
```

The full build compiles the programs, performs the score, runs the proof and examples, and prints the four main editions. The separate study script renders Boiling, Return, Cascade, HotMetal, Residue, Flakes, Midair and Solos, checks the readings and verifies audio sync. After changing only shaders or the cue sheet, run `./build.sh --edit` with the existing binaries and performance. Recompile the director after editing Tungsten code. For an individual shot use `.build/director inspect 39.85 41.1 42.1`. Backward seeks reset and replay the tank. Verification needs ffmpeg and ffprobe. [File hashes](research/checksums.txt) · [decode results](research/decode.txt)
