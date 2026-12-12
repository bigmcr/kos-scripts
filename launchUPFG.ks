@LAZYGLOBAL OFF.
// launchUPFG.ks - launch with a kick, a prograde first stage and UPFG guidance to orbit.
// It first simulates the launch where the ship stands, on the launchpad or landed, to find a plan, then
// LAUNCHES WITH IT BY ITSELF after 30 s (confirmTime):
// End quits instead, and Enter launches at once.
// Not yet flown in the game: a launch from the ground (landed), and one from a body without an atmosphere.
// End aborts the flight at any time and releases the controls.
//
// The launch, in the simulation and in flight:
//		1. straight up until a surface speed and a height are reached
//		2. a kick: the nose tilts at a set rate to the kick angle (degrees from vertical)
//		3. the nose is held until surface prograde reaches it
//		4. surface prograde, through staging
//		5. once the dynamic pressure is low, UPFG takes over. It is first iterated until it settles, then flown to cutoff
//		   in a simplified closed loop
// A plan is a kick angle, a climb speed and a takeover, which says when UPFG takes over:
//		early takeover				as soon as the air is thin enough, even if the first engines are still burning. Without
//									air, it is tried from the end of the vertical climb on
//		takeover after separation	only after a separation whose engines light by their own staging, once the air is thin
//									enough (at once, without air). Those engines can be lit later than usual, by the length of the coast (0 s
//									lights them at the usual time), so that the ship can turn before they push. This suits a
//									strong first stage under a weak upper stage, which is otherwise thrown too high
// Neither delays any staging by itself: only a coast of more than 0 s does. Where the air is only thin enough after the
// separation, an early takeover would be the same as one after it with a coast of 0 s, and only the latter is flown.
//
// A target more than transferAbove over the atmosphere (50 km in stock, otherwise 100 km) is not flown to directly.
// Guidance cuts the engines at the low point of a transfer orbit (transferLowPoint over the atmosphere) whose apoapsis
// is the target altitude, the ship coasts there, and a second burn (a maneuver node, flown by Exec) makes the orbit
// circular. That needs engines that can be shut down and started again (and without stock rockets, RCS to settle their
// propellant). Without them, or without a plan that way, the insertion is direct.
// A plan is within the limits if it reaches the target orbit, the climb stays under the side load limit, the turn at
// the takeover can be made in the time there is, and the thrust does not swing too far during the rest of the flight.
// The search tries a range of kicks with each coast and takes the heaviest plan. With flyErrorCases set, it also flies
// the heaviest plans with errors, correcting toward their paths the way the flight will, until one passes them all.
// Other climb speeds are tried while there is no plan.
//
// Takeover after a separation is only tried if the ship has such a separation. Without stock rockets, a later stage also needs RCS that can
// fire forward (the flight will have to settle the propellant before the ignition).
//
// The ship is described by shipInfo (library.ks), which is refreshed at the start and saved with the logs:
//		stages, in the order that they drop		shipInfo["Stage n"], highest number first
//		mass of each stage						"CurrentMass"
//		usable propellant						"fuelMass", no more than the "PropellantMass" that the stage itself holds
//		engines of each stage					the engines among "FuelParts" (which leaves out cargo and separation motors)
// The engines that push at liftoff are those lit by the time the ship leaves the pad: engines may be lit a staging or
// more before the one that releases the launch clamps, to come up to thrust (see simFindLiftoff).
// Thrust and ISP at other air pressures are not in shipInfo, so those are read from the engines. Staging follows what
// stageIfNeeded and stageFunction do, and the corrections are limited to maxAOA.
// From librarySolvers.ks: keplerPropagate (the coast in each guidance cycle), burnGravity and stagingGap.
// From libraryVehicle.ks (loaded by loop): the vehicle model that the simulation and guidance share with the burn
// solver, with its staging rules, engines, phases and the engines' spool up and ignition delay (settings below).
// From libraryFlightSim.ks (loaded by loop too): the atmosphere tables of the body, the drag model, and the step of a simulated
// flight (the air, the engines and throttle, the midpoint step). From libraryFlightLive.ks: the fixed axes, reading the engines,
// the throttle and attitude commands, and the text helpers of the flight screen.
//
// A ship can start landed instead of on the launchpad, as to leave the Mun. It keeps the attitude that it stands in until
// it has climbed standHeight, and its landing gear is retracted at the kick. Engines that are staged already are used, and
// are started if they have been shut down, so a descent stage with propellant left is burned first (stage it away before
// the run to leave it on the ground). Neither the simulation nor the flight knows anything about the terrain.
//
// Over a body without an atmosphere:
//		guidance can take over as soon as the vertical climb ends, and may then turn the ship by up to airlessTurn
//		a target higher than airlessLowPoint is reached through a transfer orbit from that height
//		the g limit is no more than airlessThrustRatio times the surface gravity (0.66 g on the Mun)
//
// Needs the loop terminal (library.ks, librarySolvers.ks). Run it on the ground.
//		launchUPFG					search for a plan for the default orbit
//		launchUPFG,90k				search for a 90 km orbit
//		launchUPFG,90k,45			inclination 45 degrees (negative launches to the south)
//
// The g limit (MaxG in the settings lexicon) is on the acceleration felt on board, thrust and drag together, in standard g
// (9.81 m/s^2) on every body: 3 g with crew aboard, and none without (flightDefaults). It is held by throttling for as long as the engines allow it. Engines that cannot be throttled keep full thrust, and
// the others do not go below their lowest throttle, so the acceleration can be above the limit. For guidance, which
// starts where the air is thin, drag is left out and the rest of the flight is split into phases of constant thrust and
// of held acceleration.
// Logs go to the archive, as "0:Logs/launchUPFG <ship> <real time> <kind>.csv" (see the logging section).
//
// In flight the same rules are followed from what the ship measures: the kick to the planned heading, corrections toward
// the planned path, staging when stageIfNeeded asks for it (library.ks), the coast after its separation, and guidance
// that runs a UPFG cycle every GuideCycle seconds until the engine cutoff. The target plane is the one over the pad at
// liftoff. A LAN that is given is met by waiting for it before the liftoff (see finalLAN). With physics warp allowed (physicsWarpPerm), the flight is warped at that level
// from WarpStartDelay after the liftoff until WarpCutoffLead before the cutoff. The warp is set only at those two moments,
// so a level changed by hand in between is kept; time is put back to normal after the cutoff in any case. After a cutoff
// in a transfer orbit, a maneuver node is made at the apoapsis and Exec is run to fly it. The omni antennae are
// extended once the dynamic pressure has come back below antennaQ, or is below it high up, or at once without an
// atmosphere.
//
// Limits of the simulation: no lift or wind, the ship turns instantly (the turn limits stand in for how fast it can really turn), drag is
// a single estimated drag area, and the plane is taken to pass over the launch site at liftoff.
// Fuel lines are taken to be laid as for asparagus staging, since the script cannot see where they lead: a stage with
// fuel lines in it feeds every engine that burns while it is still attached, and is drained before their own tanks. Lines
// that only lead past the next stage to a core are modelled wrongly.
// An engine is taken to light at liftoff, when a staging at or below its stage number drops something, or when nothing
// else is burning. An air start while other engines burn and nothing drops is not simulated.
// The compass direction of the kick starts as the direction of the target plane over the pad. The turning of the body
// carries the ship's track away from it during the climb, so the direction is then adjusted from the error from the plane
// that each simulated flight has at its handoff (see simHeadingTurn).

// Altitude of the circular orbit. Defaults to 20 km, or 5 km above the atmosphere if that is higher.
PARAMETER targetAltitude IS "Default".
// Inclination of the orbit. A negative value launches to the south.
PARAMETER finalInclination IS 0.
// Longitude of the ascending node. "Current" launches into the plane over the launch site. With a number, the operator is
// first asked which launch window to take (WaitForLaunchWindow.ks), and once the plan is accepted the script warps until
// the site passes under that plane going the same way. A negative inclination with a LAN is read as GravTurnLaunch reads
// it, the same plane as the positive one with the LAN turned 180 degrees, and the window chosen sets the direction.
PARAMETER finalLAN IS "Current".

// ---------------------------------------------------------------- settings
LOCAL speedFraction IS "Default".		// the vertical climb ends at this fraction of the final orbital speed. "Default"
										// is 0.03 with stock rockets, and 0.02 without
LOCAL speedRaiseFactor IS 1.5.			// without a plan that passes every error case, the speed is raised by this factor,
LOCAL speedLowerFactor IS 2.			// or divided by this one if kicks went over the side load limit,
LOCAL speedTries IS 2.					// at most this many times
// The kick heading (see simHeadingTurn)
LOCAL headingDeadband IS 0.5.			// degrees. A smaller correction than this is not made
LOCAL headingStepLimit IS 5.			// degrees. The most that one correction turns the heading
LOCAL headingPolishes IS 3.				// times that the best plan of a search is flown again with a corrected heading, at most
LOCAL headingPieces IS 4.				// steps of each thrust phase in the sums that give the correction
LOCAL clearanceHeight IS 100.			// m above the start. The kick also waits for this height
LOCAL standHeight IS 5.					// m. A ship that starts landed keeps the attitude that it stands in until it has climbed this
LOCAL kickRate IS 3.					// degrees per second
LOCAL holdTimeout IS 20.				// s after the nose reaches the kick angle, prograde flight starts anyway
LOCAL kickChoice IS "Search".			// "Search", or a kick angle in degrees to search with that kick only
// The settings shared with other scripts that fly the ship (the g limit, how the engines respond, staging, the loop times) are in the lexicon
// settings, which flightDefaults (libraryFlightCommon.ks) makes and describes. Change a value here: SET settings["MaxG"] TO 2.
LOCAL settings IS flightDefaults().
// (the waits of stageFunction between one staging and the next are stagingLongWait, stagingShortWait and stagingNeedsLongWait in library.ks)
LOCAL handoffQ IS 1000.					// Pa. The handoff needs a dynamic pressure below this
LOCAL antennaQ IS 500.					// Pa. In flight the omni antennae are extended once the dynamic pressure has fallen
										// back below this, or is below it above half the atmosphere's height, so that the air
										// cannot damage them
LOCAL sideLoadLimit IS 1000.			// Pa. Dynamic pressure times the sine of the angle off prograde, for corrections
LOCAL handoffSideLimit IS 1000.			// Pa. The same, for the turn to guidance's first command. A ship with a weak upper stage
										// may do better with handoffQ 3000 and this at 2000, at the cost of that side load.
LOCAL correctionGain IS 1.5.			// degrees of offset from prograde for each degree off the planned path
LOCAL maxOffset IS maxAOA.				// degrees off prograde, at most (library.ks)
// Guidance takes over as soon as the air is thin enough. If that fails it is tried again later, one step of the search
// in coast time apart (a two hundredth of the orbit period, about 10 s at Kerbin)
LOCAL handoffTries IS 2.				// attempts before a flight with a coast is given up
LOCAL directTries IS 6.					// attempts without a coast, where a later takeover is the only other choice
LOCAL kickList IS LIST(0.25, 0.5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 13, 16, 20, 25, 30, 37, 45).
LOCAL kickResolution IS 0.25.			// degrees. The search stops narrowing the kick at this step
LOCAL failuresToStop IS 3.				// the sweep stops after this many kicks in a row that are too flat or too hard on
										// the ship for guidance to take over, beyond one that is not
// Takeover after a separation: the search tries each of these coasts, the extra time before the engines after the
// separation light, as well as an early takeover (see the top of the script).
LOCAL coastFractions IS LIST(0, 0.02, 0.035, 0.05).	// of the period of the target orbit (0, 38, 67 and 96 s at Kerbin)
LOCAL coastResolution IS 3.				// s. The search stops narrowing the coast at this step
LOCAL coastSetting IS "Default".		// TRUE or FALSE. "Default" allows it with stock rockets, and otherwise only if a
										// later stage has RCS that can fire forward to settle the propellant
LOCAL coastMaxQ IS 5000.				// Pa. No extra coast after a separation in thicker air than this
// Insertion through a transfer orbit (see the top of the script). Altitudes are above the atmosphere, or the ground
LOCAL transferAbove IS "Default".		// m. A target higher than this is reached through a transfer orbit. "Default" is
										// 50000 with stock rockets, and 100000 without
LOCAL transferLowPoint IS 5000.			// m. The low point of the transfer orbit, where the first burn ends
// Over a body without an atmosphere (see the top of the script)
LOCAL airlessLowPoint IS 20000.			// m. The low point of the transfer orbit, which any higher target is reached through
LOCAL airlessThrustRatio IS 4.			// the most thrust, as a multiple of the surface gravity. A lower g limit still holds
LOCAL airlessTurn IS 90.				// degrees the ship may have to turn with no time to do it, when guidance takes over
LOCAL swingSkip IS 172.					// degrees. A direct insertion for which guidance predicts a swing of the thrust
										// above this is not flown to cutoff: none has reached orbit within the limits
// Giving up on a ship. If the first climb speed gives no plan and at every takeover the engines left were too weak to get
// the ship to orbital speed before it falls back (see simTooWeak), the search ends. Too weak is both of:
LOCAL weakAccel IS 0.5.					// the average acceleration of the burn is below this share of the local gravity, and
LOCAL weakTime IS 1.5.					// the burn is longer than this many times the time that the ship stays up without thrust
LOCAL overshootRatio IS 1.25.			// without a plan, an apoapsis this many times the target at every takeover is reported
// What a plan has to stay within, as well as reaching the orbit
LOCAL turnAllowance IS 30.				// degrees the ship may have to turn with no time to do it, when guidance takes over
LOCAL turnRateSetting IS "Default".		// degrees per second of further turn allowed for each second before the engines
										// push. "Default" is 3 with stock rockets, and 1.5 without
LOCAL maxBurnSwing IS 110.				// degrees that the thrust may swing away from its direction at the first push
LOCAL maxSideLoad IS 2000.				// Pa. Dynamic pressure times the sine of the angle off prograde, at most, during the
										// climb. A large kick at speed in thick air goes over it
LOCAL flyErrorCases IS FALSE.			// TRUE flies the best plans with thrust and drag errors before choosing one, which
										// takes longer. Without it, nothing checks how a plan stands up to errors
LOCAL checkTries IS 4.					// plans that are flown with errors, before settling for the best of them
LOCAL refinePasses IS 24.				// steps of the search around the best plan, at most
LOCAL flightLogInterval IS 2.			// s between rows of the flight log
LOCAL verifyStep IS 2.					// s between guidance cycles in the simulated flight to orbit, or a hundredth of the
										// time to go if that is more
// the flight
LOCAL confirmTime IS 30.				// s after the results appear until the plan is accepted, unless End is pressed
LOCAL resultsShown IS 0.				// game time (s) when they appeared
LOCAL windowSettle IS 10.				// s on the pad after the warp to a launch window, before the liftoff
LOCAL padStagingTime IS 0.5.			// s from a staging on the pad to the next, which engines lit before liftoff burn for

// ---------------------------------------------------------------- logging
// The log context, the logging functions and what the two clocks mean are in libraryFlightCommon.ks.
LOCAL logContext IS flightLogContext("launchUPFG").
LOCAL logBase IS logContext["Base"].
LOCAL summaryPath IS logContext["Summary"].
LOCAL setupPath IS logBase + " setup.csv".
LOCAL candidatePath IS logBase + " candidates.csv".
LOCAL flightPath IS logBase + " flight.csv".
LOCAL guidancePath IS logBase + " guidance.csv".
LOCAL shipInfoPath IS logBase + " shipInfo.csv".
LOCAL phasesPath IS logBase + " phases.csv".
LOCAL handoffPath IS logBase + " handoffs.csv".
LOCAL timingPath IS logContext["Timing"].
// ---------------------------------------------------------------- inputs
resetAbort().
CLEARSCREEN.
PRINT "launchUPFG prelaunch simulation. Press End to abort".

LOCAL inputError IS "".
LOCAL bodyRadius IS SHIP:BODY:RADIUS.
LOCAL bodyMu IS SHIP:BODY:MU.
LOCAL hasAtmosphere IS SHIP:BODY:ATM:EXISTS.
LOCAL atmosphereHeight IS 0.
IF hasAtmosphere SET atmosphereHeight TO SHIP:BODY:ATM:HEIGHT.
LOCAL surfaceGravity IS bodyMu / (bodyRadius * bodyRadius).

LOCAL orbitAltitude IS MAX(20000, atmosphereHeight + 5000).
IF NOT (targetAltitude:TYPENAME = "String" AND targetAltitude = "Default") {
	SET orbitAltitude TO processScalarParameter(targetAltitude).
}
LOCAL inclinationValue IS processScalarParameter(finalInclination).
IF orbitAltitude = errorValue SET inputError TO "The altitude is not a number (use 90000 or 90k)".
ELSE IF inclinationValue = errorValue SET inputError TO "The inclination is not a number".
ELSE IF orbitAltitude <= atmosphereHeight SET inputError TO "The orbit is inside the atmosphere".
IF SHIP:VELOCITY:SURFACE:MAG > 1 SET inputError TO "The ship is moving. Run this on the ground".
// a LAN that is given has to be waited for. An equatorial orbit has none
LOCAL useWindow IS NOT (finalLAN:TYPENAME = "String" AND finalLAN = "Current").
LOCAL lanValue IS 0.
IF useWindow {
	SET lanValue TO processScalarParameter(finalLAN).
	IF lanValue = errorValue SET inputError TO "The LAN must be Current or a number".
	ELSE IF inclinationValue <> errorValue {
		// a launch site is never exactly on the equator, so the window cannot be found for an inclination as small as this
		IF ABS(inclinationValue) < 0.01 {
			SET inclinationValue TO 0.
			SET useWindow TO FALSE.
		} ELSE IF inclinationValue < 0 {
			SET lanValue TO normalizeAngle360(lanValue + 180).
			SET inclinationValue TO -inclinationValue.
		}
	}
}
// set by WaitForLaunchWindow.ks
GLOBAL abortLaunch IS FALSE.
GLOBAL launchWindowNorth IS TRUE.
LOCAL singleKick IS -1.
IF NOT (kickChoice:TYPENAME = "String" AND kickChoice = "Search") {
	SET singleKick TO processScalarParameter(kickChoice).
	IF singleKick = errorValue OR singleKick < 0 OR singleKick > 60 SET inputError TO "The kick must be Search or 0 to 60 degrees".
}
IF speedFraction:TYPENAME = "String" {
	SET speedFraction TO 0.03.
	IF NOT isStock() SET speedFraction TO 0.02.
}
IF transferAbove:TYPENAME = "String" {
	SET transferAbove TO 50000.
	IF NOT isStock() SET transferAbove TO 100000.
}
IF NOT hasAtmosphere {
	SET transferAbove TO 0.
	SET transferLowPoint TO airlessLowPoint.
	SET turnAllowance TO airlessTurn.
}
IF settings["MaxG"] * g_0 <= surfaceGravity SET inputError TO "The g limit is not above the surface gravity".
// without an atmosphere a harder push than this leaves no time to gain the height of the orbit
IF NOT hasAtmosphere SET settings["MaxG"] TO MIN(settings["MaxG"], airlessThrustRatio * surfaceGravity / g_0).

// ---------------------------------------------------------------- atmosphere
// Tables of pressure (atmospheres) and density (kg/m^3) against altitude, made by atmosphereBuild (libraryFlightSim.ks)
LOCAL airModel IS LEXICON("Exists", FALSE).
LOCAL seaPressure IS 0.

LOCAL FUNCTION simBuildAtmosphere {
	SET airModel TO atmosphereBuild(SHIP:BODY).
	FOR tableRow IN airModel["Rows"] flightLogWrite(flightLogRow(tableRow), setupPath).
	SET seaPressure TO airModel["SeaPressure"].
}
// ---------------------------------------------------------------- vehicle
// The vehicle model (groups, clusters, staging rules, engines, phases) is in libraryVehicle.ks, which describes what is in
// them. vehicle is the one built by simBuildVehicle, and groups, clusters, pressurePoints and liftoffMass are what it holds
// that the rest of this script reads.
// The stage number once the ship has left the pad, and the engines that push it then (see simFindLiftoff)
LOCAL liftoffStage IS -1.
LOCAL liftoffList IS LIST().
LOCAL vehicle IS LEXICON("WalkSeparated", FALSE).
LOCAL groups IS LIST().
LOCAL clusters IS LIST().
LOCAL pressurePoints IS LIST(0, 0.1, 0.25, 0.5, 1).
LOCAL liftoffMass IS 0.

// Sets liftoffStage and liftoffList, on the pad. Engines may be lit in stagings before the ship leaves it, and be held
// by launch clamps until they are up to thrust, while others (often solid boosters) light with the staging that releases
// the clamps. The ship leaves with the staging that releases the last clamp or, if the engines lit by then cannot lift
// it, with the first later one that gives them enough, as long as that drops none of them. Without engines, liftoffStage
// is -1. Needs shipInfo.
LOCAL FUNCTION simFindLiftoff {
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	LOCAL shipEngines IS LIST().
	FOR oneEngine IN engineList {
		IF isShipEngine(oneEngine) AND NOT isSpentEngine(oneEngine) shipEngines:ADD(oneEngine).
	}
	liftoffList:CLEAR().
	SET liftoffStage TO -1.
	FOR oneEngine IN shipEngines SET liftoffStage TO MAX(liftoffStage, oneEngine:STAGE).
	IF liftoffStage < 0 RETURN.
	LOCAL clampMass IS 0.
	FOR onePart IN SHIP:PARTS {
		IF onePart:HASMODULE("LaunchClamp") {
			SET liftoffStage TO MIN(liftoffStage, onePart:STAGE).
			SET clampMass TO clampMass + onePart:MASS * 1000.
		}
	}
	LOCAL weight IS (SHIP:MASS * 1000 - clampMass) * bodyMu / (SHIP:POSITION - SHIP:BODY:POSITION):SQRMAGNITUDE.
	LOCAL searching IS TRUE.
	UNTIL NOT searching {
		LOCAL thrustThen IS 0.
		LOCAL highestDrop IS -1.
		LOCAL nextStageNumber IS -1.
		FOR oneEngine IN shipEngines {
			IF oneEngine:STAGE >= liftoffStage {
				SET thrustThen TO thrustThen + oneEngine:POSSIBLETHRUST * 1000.
				SET highestDrop TO MAX(highestDrop, oneEngine:DECOUPLEDIN).
			} ELSE SET nextStageNumber TO MAX(nextStageNumber, oneEngine:STAGE).
		}
		IF thrustThen <= weight AND nextStageNumber >= 0 AND highestDrop < nextStageNumber SET liftoffStage TO nextStageNumber.
		ELSE SET searching TO FALSE.
	}
	FOR oneEngine IN shipEngines {
		IF oneEngine:STAGE >= liftoffStage liftoffList:ADD(oneEngine).
	}
}

// Builds the vehicle (libraryVehicle.ks) from shipInfo, which has to be up to date, and keeps groups, clusters and the other
// parts of it that the rest of the script reads. With logRows, what it found is reported and logged.
LOCAL FUNCTION simBuildVehicle {
	PARAMETER litEngines, logRows.
	SET vehicle TO vehicleBuildFor(litEngines, airModel, bodyRadius, settings).
	SET groups TO vehicle["Groups"].
	SET clusters TO vehicle["Clusters"].
	SET pressurePoints TO vehicle["PressurePoints"].
	SET liftoffMass TO vehicle["LiftoffMass"].
	IF logRows {
		FOR noteText IN vehicle["Notes"] flightLogReport(logContext, noteText).
		FOR engineRow IN vehicle["EngineRows"] flightLogWrite(flightLogRow(engineRow), setupPath).
	}
}

// ---------------------------------------------------------------- guidance phases
// The rest of the flight as a list of phases for UPFG is made by vehiclePhases (libraryVehicle.ks), in vacuum with the g limit
// (MaxG * g_0, held by throttling), with the spool up of the engines counted as the same impulse (spool mode 1).

// of the takeovers whose engines were too weak, the one that came nearest to being enough (see simTooWeak)
LOCAL leastShortfall IS LEXICON("Ratio", 1E12, "Burn", 0, "Aloft", 0).

// The time that the engines of a list of phases take to give a delta V, in s, without the coasts. -1 if they do not hold it
LOCAL FUNCTION simBurnTime {
	PARAMETER phaseList, wantedDv.
	LOCAL elapsed IS 0.
	LOCAL dvLeft IS wantedDv.
	FOR phase IN phaseList {
		IF phase["Kind"] <> "Coast" {
			IF phase["DeltaV"] >= dvLeft {
				IF phase["Kind"] = "Limit" RETURN elapsed + dvLeft / phase["Accel"].
				RETURN elapsed + phase["Exhaust"] / phase["Accel"] * (1 - CONSTANT:E ^ (-dvLeft / phase["Exhaust"])).
			}
			SET elapsed TO elapsed + phase["Duration"].
			SET dvLeft TO dvLeft - phase["DeltaV"].
		}
	}
	RETURN -1.
}

// Whether the engines left at a takeover are too weak to reach orbit: gaining the speed along the ground that the orbit
// needs takes them much longer than the ship stays up without them, and they push too gently to hold it up meanwhile. The
// ship stays up until it has fallen back to the takeover, or to half the height of the atmosphere if that is lower.
// Returns a lexicon of "Weak" (boolean), "Burn" and "Aloft" (s)
LOCAL FUNCTION simTooWeak {
	PARAMETER phaseList, shipPosition, shipVelocity, orbitAim.
	LOCAL answer IS LEXICON("Weak", FALSE, "Burn", 0, "Aloft", 0).
	LOCAL hereRadius IS shipPosition:MAG.
	LOCAL upDir IS shipPosition:NORMALIZED.
	LOCAL climbRate IS VDOT(shipVelocity, upDir).
	LOCAL levelSpeed IS VXCL(upDir, shipVelocity):MAG.
	LOCAL gravityHere IS bodyMu / (hereRadius * hereRadius).
	LOCAL fallRate IS gravityHere - levelSpeed * levelSpeed / hereRadius.		// the downward acceleration of a ship that coasts
	LOCAL speedWanted IS orbitAim["Speed"] - levelSpeed.
	IF fallRate <= 0 OR speedWanted <= 0 RETURN answer.
	LOCAL burnSeconds IS simBurnTime(phaseList, speedWanted).
	IF burnSeconds <= 0 RETURN answer.			// not enough delta V is found by guidance
	LOCAL dropHeight IS MAX(0, hereRadius - bodyRadius - atmosphereHeight / 2).
	LOCAL aloftSeconds IS (climbRate + SQRT(climbRate * climbRate + 2 * fallRate * dropHeight)) / fallRate.
	SET answer["Burn"] TO burnSeconds.
	SET answer["Aloft"] TO aloftSeconds.
	SET answer["Weak"] TO speedWanted / burnSeconds < weakAccel * gravityHere AND burnSeconds > weakTime * aloftSeconds.
	RETURN answer.
}

// writes a list of phases to the phase log. Run 0 is the whole flight from the pad.
LOCAL FUNCTION simLogPhases {
	PARAMETER phaseList, startTime, runNumber, tryNumber.
	LOCAL rowList IS LIST().
	LOCAL phaseStart IS startTime.
	LOCAL phaseNumber IS 0.
	FOR phase IN phaseList {
		rowList:ADD(flightLogRow(LIST(runNumber, tryNumber, phaseNumber, phase["Kind"], phaseStart, phase["Duration"], phase["DeltaV"],
			phase["Accel"], phase["Exhaust"], phase["StartMass"], phase["EndMass"], flightLogElapsed(logContext)))).
		SET phaseStart TO phaseStart + phase["Duration"].
		SET phaseNumber TO phaseNumber + 1.
	}
	burnLogFlush(phasesPath, rowList, TRUE).
}

// ---------------------------------------------------------------- UPFG
// The first guess: cutoff 20 degrees downrange, with no gravity or turning corrections
LOCAL FUNCTION simGuess {
	PARAMETER shipPosition, shipVelocity, orbitAim.
	LOCAL upDir IS shipPosition:NORMALIZED.
	LOCAL forwardDir IS VCRS(orbitAim["Normal"], upDir):NORMALIZED.
	LOCAL guessPosition IS (upDir * COS(20) + forwardDir * SIN(20)) * orbitAim["Radius"].
	RETURN LEXICON("Vgo", VCRS(orbitAim["Normal"], guessPosition:NORMALIZED) * orbitAim["Speed"] - shipVelocity,
		"CutoffPosition", guessPosition, "Rgrav", V(0, 0, 0), "Rbias", V(0, 0, 0), "Tgo", 0,
		"Lambda", forwardDir, "LambdaDot", V(0, 0, 0), "TimeLambda", 0, "Margin", 0, "Error", "").
}

// One UPFG cycle. The thrust direction is unit(Lambda + LambdaDot * (t - TimeLambda)). Returns a new lexicon like the one
// from simGuess. "Error" is a reason if the cycle could not be done, "Margin" is the delta V left over (m/s).
// kOS ignores case, so the integrals are named in full.
LOCAL FUNCTION simUpfg {
	PARAMETER phaseList, shipPosition, shipVelocity, previous, orbitAim.
	LOCAL result IS LEXICON("Vgo", previous["Vgo"], "CutoffPosition", previous["CutoffPosition"], "Rgrav", previous["Rgrav"],
		"Rbias", previous["Rbias"], "Tgo", previous["Tgo"], "Lambda", previous["Lambda"], "LambdaDot", previous["LambdaDot"],
		"TimeLambda", previous["TimeLambda"], "Margin", 0, "Error", "").
	LOCAL velocityToGo IS previous["Vgo"].
	LOCAL neededDeltaV IS velocityToGo:MAG.
	IF neededDeltaV > 30000 OR neededDeltaV < 0.01 {
		SET result["Error"] TO "velocity to go out of range".
		RETURN result.
	}
	LOCAL availableDeltaV IS 0.
	LOCAL lastThrust IS -1.
	LOCAL phaseIndex IS 0.
	UNTIL phaseIndex >= phaseList:LENGTH {
		IF phaseList[phaseIndex]["Kind"] <> "Coast" {
			SET availableDeltaV TO availableDeltaV + phaseList[phaseIndex]["DeltaV"].
			SET lastThrust TO phaseIndex.
		}
		SET phaseIndex TO phaseIndex + 1.
	}
	IF lastThrust < 0 {
		SET result["Error"] TO "no thrust left".
		RETURN result.
	}
	SET result["Margin"] TO availableDeltaV - neededDeltaV.

	// the burn time of each phase, the integrals of the thrust, and the phase that the burn ends in
	LOCAL sumL IS 0.
	LOCAL sumJ IS 0.
	LOCAL sumS IS 0.
	LOCAL sumQ IS 0.
	LOCAL sumP IS 0.
	LOCAL sumH IS 0.
	LOCAL timeBefore IS 0.
	LOCAL usedDeltaV IS 0.
	LOCAL ended IS FALSE.
	SET phaseIndex TO 0.
	UNTIL ended OR phaseIndex >= phaseList:LENGTH {
		LOCAL phase IS phaseList[phaseIndex].
		LOCAL phaseTime IS phase["Duration"].
		LOCAL phaseDeltaV IS 0.
		LOCAL partJ IS 0.
		LOCAL partialS IS 0.
		LOCAL partQ IS 0.
		LOCAL partP IS 0.
		IF phase["Kind"] <> "Coast" {
			SET phaseDeltaV TO phase["DeltaV"].
			IF usedDeltaV + phaseDeltaV >= neededDeltaV OR phaseIndex = lastThrust {
				SET phaseDeltaV TO neededDeltaV - usedDeltaV.
				SET ended TO TRUE.
				IF phase["Kind"] = "Thrust" {
					IF phaseDeltaV / phase["Exhaust"] > 20 {
						SET result["Error"] TO "far too little delta V".
						RETURN result.
					}
					SET phaseTime TO phase["Exhaust"] / phase["Accel"] * (1 - CONSTANT:E ^ (-phaseDeltaV / phase["Exhaust"])).
				} ELSE SET phaseTime TO phaseDeltaV / phase["Accel"].
			}
			IF phase["Kind"] = "Thrust" {
				LOCAL burnTau IS phase["Exhaust"] / phase["Accel"].
				SET partJ TO burnTau * phaseDeltaV - phase["Exhaust"] * phaseTime.
				SET partialS TO phaseTime * phaseDeltaV - partJ.
				SET partQ TO partialS * (burnTau + timeBefore) - phase["Exhaust"] * phaseTime * phaseTime / 2.
				SET partP TO partQ * (burnTau + timeBefore) - (phase["Exhaust"] * phaseTime * phaseTime / 2) * (phaseTime / 3 + timeBefore).
			} ELSE {
				SET partJ TO phaseDeltaV * phaseTime / 2.
				SET partialS TO partJ.
				SET partQ TO partialS * (phaseTime / 3 + timeBefore).
				SET partP TO partialS * (phaseTime * phaseTime + 4 * phaseTime * timeBefore + 6 * timeBefore * timeBefore) / 6.
			}
			SET usedDeltaV TO usedDeltaV + phaseDeltaV.
		}
		// these three use the old sumL, sumJ and sumH
		SET sumS TO sumS + partialS + sumL * phaseTime.
		SET sumQ TO sumQ + partQ + sumJ * phaseTime.
		SET sumP TO sumP + partP + sumH * phaseTime.
		SET sumL TO sumL + phaseDeltaV.
		SET sumJ TO sumJ + partJ + phaseDeltaV * timeBefore.
		SET sumH TO sumJ * (timeBefore + phaseTime) - sumQ.
		SET timeBefore TO timeBefore + phaseTime.
		SET phaseIndex TO phaseIndex + 1.
	}
	LOCAL timeToGo IS timeBefore.
	IF timeToGo > 3000 OR timeToGo <= 0 OR sumL <= 0 OR sumJ <= 0 {
		SET result["Error"] TO "time to go out of range".
		RETURN result.
	}

	LOCAL planeAxis IS -orbitAim["Normal"].
	LOCAL lambdaVector IS velocityToGo:NORMALIZED.
	LOCAL timeLambda IS sumJ / sumL.
	LOCAL gravityOffset IS previous["Rgrav"].
	IF previous["Tgo"] > 0 SET gravityOffset TO gravityOffset * ((timeToGo / previous["Tgo"]) ^ 2).
	LOCAL positionToGo IS previous["CutoffPosition"] - (shipPosition + shipVelocity * timeToGo + gravityOffset).
	// the downrange position is free: that component is chosen so that dot(lambda, positionToGo) = sumS
	LOCAL downAxis IS VCRS(previous["CutoffPosition"], planeAxis):NORMALIZED.
	LOCAL crossPart IS positionToGo - downAxis * VDOT(downAxis, positionToGo).
	LOCAL downShare IS VDOT(lambdaVector, downAxis).
	IF ABS(downShare) < 0.001 {
		SET result["Error"] TO "steering has no downrange part".
		RETURN result.
	}
	SET positionToGo TO crossPart + downAxis * ((sumS - VDOT(lambdaVector, crossPart)) / downShare) + previous["Rbias"].
	LOCAL denominator IS sumQ - sumS * sumJ / sumL.
	IF ABS(denominator) < 0.001 {
		SET result["Error"] TO "steering cannot be solved".
		RETURN result.
	}
	LOCAL lambdaRate IS (positionToGo - lambdaVector * sumS) * (1 / denominator).

	// a turning thrust vector delivers slightly less along lambda
	LOCAL startAim IS (lambdaVector - lambdaRate * timeLambda):NORMALIZED.
	LOCAL turnAngle IS VANG(startAim, lambdaVector) * CONSTANT:DEGTORAD.
	LOCAL turnRate IS -turnAngle * sumL / sumJ.
	LOCAL thrustVelocity IS lambdaVector * (sumL - sumL * turnAngle * turnAngle / 2 - sumJ * turnAngle * turnRate - sumH * turnRate * turnRate / 2).
	LOCAL turnAxis IS V(0, 0, 0).
	IF lambdaRate:MAG > 0 SET turnAxis TO lambdaRate:NORMALIZED.
	LOCAL thrustPosition IS lambdaVector * (sumS - sumS * turnAngle * turnAngle / 2 - sumQ * turnAngle * turnRate - sumP * turnRate * turnRate / 2)
		- turnAxis * (sumS * turnAngle + sumQ * turnRate).
	LOCAL velocityBias IS velocityToGo - thrustVelocity.
	LOCAL positionBias IS positionToGo - thrustPosition.

	// gravity, from a coast that starts at an offset state chosen to mimic the burn
	LOCAL offsetPosition IS shipPosition - thrustPosition * 0.1 - thrustVelocity * (timeToGo / 30).
	LOCAL offsetVelocity IS shipVelocity + thrustPosition * (1.2 / timeToGo) - thrustVelocity * 0.1.
	// a solution that has run far off can give a start that keplerPropagate cannot handle (it would stop the script)
	IF offsetPosition:MAG < bodyRadius * 0.5 OR offsetVelocity:SQRMAGNITUDE > 16 * bodyMu / bodyRadius {
		SET result["Error"] TO "guidance path out of range".
		RETURN result.
	}
	LOCAL coasted IS keplerPropagate(offsetPosition, offsetVelocity, timeToGo, bodyMu).		// librarySolvers.ks
	SET gravityOffset TO coasted[0] - offsetPosition - offsetVelocity * timeToGo.
	LOCAL gravityVelocity IS coasted[1] - offsetVelocity.

	// correct the target
	LOCAL predicted IS shipPosition + shipVelocity * timeToGo + gravityOffset + thrustPosition.
	SET predicted TO predicted - planeAxis * VDOT(planeAxis, predicted).
	LOCAL cutoffPosition IS predicted:NORMALIZED * orbitAim["Radius"].
	LOCAL cutoffVelocity IS VCRS(cutoffPosition:NORMALIZED, planeAxis) * orbitAim["Speed"].

	SET result["Vgo"] TO cutoffVelocity - shipVelocity - gravityVelocity + velocityBias.
	SET result["CutoffPosition"] TO cutoffPosition.
	SET result["Rgrav"] TO gravityOffset.
	SET result["Rbias"] TO positionBias.
	SET result["Tgo"] TO timeToGo.
	SET result["Lambda"] TO lambdaVector.
	SET result["LambdaDot"] TO lambdaRate.
	SET result["TimeLambda"] TO timeLambda.
	RETURN result.
}

// the commanded thrust direction, a time after the cycle that made the solution
LOCAL FUNCTION simAim {
	PARAMETER solution, sinceCycle.
	RETURN (solution["Lambda"] + solution["LambdaDot"] * (sinceCycle - solution["TimeLambda"])):NORMALIZED.
}

// Iterates UPFG from a state until the time to go settles, then checks that it stays there.
// Returns a lexicon of "Solution", "Passes" and "Error" ("" if it settled)
LOCAL FUNCTION simConverge {
	PARAMETER phaseList, shipPosition, shipVelocity, orbitAim, runNumber, tryNumber.
	LOCAL solution IS simGuess(shipPosition, shipVelocity, orbitAim).
	LOCAL rowList IS LIST().
	LOCAL passNumber IS 0.
	LOCAL quietPasses IS 0.
	LOCAL settledTime IS -1.
	LOCAL extraPasses IS 0.
	LOCAL failure IS "".
	LOCAL finished IS FALSE.
	UNTIL finished {
		SET passNumber TO passNumber + 1.
		LOCAL previousTime IS solution["Tgo"].
		SET solution TO simUpfg(phaseList, shipPosition, shipVelocity, solution, orbitAim).
		IF solution["Error"] <> "" {
			SET failure TO solution["Error"].
			SET finished TO TRUE.
		} ELSE {
			LOCAL upDir IS shipPosition:NORMALIZED.
			rowList:ADD(flightLogRow(LIST(runNumber, tryNumber, "Converge", passNumber, solution["Tgo"], solution["Vgo"]:MAG,
				90 - VANG(upDir, solution["Lambda"]), 90 - VANG(upDir, simAim(solution, 0)), "",
				VANG(simAim(solution, 0), solution["Lambda"]), solution["Margin"], "", "", "", flightLogElapsed(logContext)))).
			IF settledTime < 0 {
				IF ABS(solution["Tgo"] - previousTime) < 0.1 SET quietPasses TO quietPasses + 1.
				ELSE SET quietPasses TO 0.
				IF quietPasses >= 3 AND passNumber >= 6 SET settledTime TO solution["Tgo"].
				ELSE IF passNumber >= 40 {
					SET failure TO "guidance did not settle".
					SET finished TO TRUE.
				}
			} ELSE {
				SET extraPasses TO extraPasses + 1.
				IF extraPasses >= 10 {
					SET finished TO TRUE.
					IF ABS(solution["Tgo"] - settledTime) > MAX(1, 0.01 * settledTime) SET failure TO "guidance kept drifting".
				}
			}
		}
	}
	burnLogFlush(guidancePath, rowList, TRUE).
	RETURN LEXICON("Solution", solution, "Passes", passNumber, "Error", failure).
}

// ---------------------------------------------------------------- the flight to orbit
LOCAL turnPerSecond IS 3.		// degrees of turn allowed for each second before the engines push, see turnRateSetting
// the phases that are left after a time in the first of them
LOCAL FUNCTION simRemaining {
	PARAMETER phaseList, firstPhase, timeInPhase.
	LOCAL laterPhases IS LIST().
	LOCAL phase IS phaseList[firstPhase].
	LOCAL timeLeft IS MAX(0, phase["Duration"] - timeInPhase).
	LOCAL partPhase IS LEXICON("Kind", phase["Kind"], "Exhaust", phase["Exhaust"], "Accel", phase["Accel"], "Duration", timeLeft,
		"DeltaV", 0, "StartMass", phase["StartMass"], "EndMass", phase["EndMass"], "Flow", phase["Flow"],
		"FullThrust", phase["FullThrust"], "Restart", phase["Restart"]).
	IF phase["Kind"] = "Thrust" {
		LOCAL massShare IS MAX(0.000001, 1 - phase["Accel"] * timeInPhase / phase["Exhaust"]).
		SET partPhase["Accel"] TO phase["Accel"] / massShare.
		SET partPhase["DeltaV"] TO MAX(0, phase["DeltaV"] + phase["Exhaust"] * LN(massShare)).
	} ELSE IF phase["Kind"] = "Limit" SET partPhase["DeltaV"] TO phase["Accel"] * timeLeft.
	laterPhases:ADD(partPhase).
	LOCAL phaseIndex IS firstPhase + 1.
	UNTIL phaseIndex >= phaseList:LENGTH {
		laterPhases:ADD(phaseList[phaseIndex]).
		SET phaseIndex TO phaseIndex + 1.
	}
	RETURN laterPhases.
}

LOCAL FUNCTION simPhaseMass {
	PARAMETER phase, timeInPhase.
	IF phase["Kind"] = "Thrust" RETURN phase["StartMass"] - phase["Flow"] * timeInPhase.
	IF phase["Kind"] = "Limit" RETURN phase["StartMass"] * CONSTANT:E ^ (-phase["Accel"] * timeInPhase / phase["Exhaust"]).
	RETURN phase["StartMass"].
}

// A further burn after the cutoff, in what the phases have left from there. Returns a lexicon of "Mass" (kg, after the
// burn, -1 if they cannot deliver it) and "Accel" (m/s^2 at its end at full throttle)
LOCAL FUNCTION simAfterBurn {
	PARAMETER phaseList, cutoffPhase, timeInPhase, cutoffMass, wantedDeltaV.
	LOCAL laterPhases IS simRemaining(phaseList, cutoffPhase, timeInPhase).
	LOCAL massNow IS cutoffMass.
	LOCAL stillNeeded IS wantedDeltaV.
	LOCAL phaseIndex IS 0.
	UNTIL phaseIndex >= laterPhases:LENGTH {
		LOCAL phase IS laterPhases[phaseIndex].
		IF phase["Kind"] <> "Coast" {
			// a later phase may start lighter, after parts have been dropped
			IF phaseIndex > 0 SET massNow TO phase["StartMass"].
			IF stillNeeded <= phase["DeltaV"] {
				SET massNow TO massNow * CONSTANT:E ^ (-stillNeeded / phase["Exhaust"]).
				RETURN LEXICON("Mass", massNow, "Accel", phase["FullThrust"] / massNow).
			}
			SET stillNeeded TO stillNeeded - phase["DeltaV"].
		}
		SET phaseIndex TO phaseIndex + 1.
	}
	RETURN LEXICON("Mass", -1, "Accel", 0).
}

// Flies the guidance to cutoff, with a cycle every verifyStep seconds, and checks the turning against the limits:
// the turn from startAim, the way the ship points at the handoff, to the direction of the first push, which may be larger
// the longer there is before it, and the swing of the thrust away from that first direction during the rest of the flight.
// Returns a lexicon of "Error" ("" if the orbit was reached within the limits), "CutoffTime", "AltitudeError",
// "VerticalError", "SpeedError", "PlaneError", "LowestPitch", "HighestPitch", "HighestAccel" (m/s^2), "LowestAltitude",
// "FinalMass", "Turn" and "TurnAllowed" (degrees), "TurnTime" (s from the handoff to the first push), "BurnSwing"
// (degrees), "Excess" (degrees over a limit, if that is the error), and "CutoffPhase" and "CutoffInto" (the phase that
// the engines were cut in, and the time into it). With stopAfterTurn the flight ends once the turn has been checked
LOCAL FUNCTION simVerify {
	PARAMETER phaseList, startPosition, startVelocity, startAim, firstSolution, orbitAim, runNumber, tryNumber, stopAfterTurn.
	LOCAL shipPosition IS startPosition.
	LOCAL shipVelocity IS startVelocity.
	LOCAL solution IS firstSolution.
	LOCAL elapsed IS 0.
	LOCAL phaseIndex IS 0.
	LOCAL timeInPhase IS 0.
	LOCAL sinceCycle IS 0.
	LOCAL thrustGain IS V(0, 0, 0).
	LOCAL frozen IS FALSE.
	LOCAL failure IS "".
	LOCAL lowestPitch IS 90.
	LOCAL highestPitch IS -90.
	LOCAL highestAccel IS 0.
	LOCAL lowestAltitude IS shipPosition:MAG - bodyRadius.
	LOCAL finalMass IS 0.
	LOCAL rowList IS LIST().
	LOCAL lastRow IS -100.
	LOCAL finished IS FALSE.
	LOCAL goalMomentum IS orbitAim["Radius"] * orbitAim["Speed"].
	LOCAL cycleTime IS MAX(verifyStep, firstSolution["Tgo"] / 100).
	LOCAL firstPush IS V(0, 0, 0).
	LOCAL turnAngle IS 0.
	LOCAL turnTime IS -1.
	LOCAL turnAllowed IS turnAllowance.
	LOCAL burnSwing IS 0.
	LOCAL excess IS 0.
	LOCAL cutoffPhase IS 0.
	LOCAL cutoffInto IS 0.
	UNTIL finished {
		IF phaseIndex >= phaseList:LENGTH {
			SET failure TO "ran out of propellant".
			SET finished TO TRUE.
		} ELSE {
			// guidance cycle
			IF sinceCycle >= cycleTime - 0.001 AND NOT frozen {
				IF solution["Tgo"] - sinceCycle < 8 SET frozen TO TRUE.
				ELSE {
					SET solution["Vgo"] TO solution["Vgo"] - thrustGain.
					SET solution TO simUpfg(simRemaining(phaseList, phaseIndex, timeInPhase), shipPosition, shipVelocity, solution, orbitAim).
					SET sinceCycle TO 0.
					SET thrustGain TO V(0, 0, 0).
					IF solution["Error"] <> "" {
						SET failure TO solution["Error"].
						SET finished TO TRUE.
					}
				}
			}
			IF NOT finished {
				LOCAL phase IS phaseList[phaseIndex].
				LOCAL stepTime IS MIN(cycleTime, MAX(phase["Duration"] - timeInPhase, 0.001)).
				IF NOT frozen SET stepTime TO MIN(stepTime, MAX(cycleTime - sinceCycle, 0.001)).
				ELSE SET stepTime TO MIN(stepTime, 0.5).
				LOCAL startAccel IS 0.
				LOCAL middleAccel IS 0.
				LOCAL endAccel IS 0.
				IF phase["Kind"] = "Thrust" {
					SET startAccel TO phase["Accel"] / (1 - phase["Accel"] * timeInPhase / phase["Exhaust"]).
					SET middleAccel TO phase["Accel"] / (1 - phase["Accel"] * (timeInPhase + stepTime / 2) / phase["Exhaust"]).
					SET endAccel TO phase["Accel"] / (1 - phase["Accel"] * (timeInPhase + stepTime) / phase["Exhaust"]).
				} ELSE IF phase["Kind"] = "Limit" {
					SET startAccel TO phase["Accel"].
					SET middleAccel TO phase["Accel"].
					SET endAccel TO phase["Accel"].
				}
				LOCAL aimStart IS simAim(solution, sinceCycle).
				LOCAL aimMiddle IS simAim(solution, sinceCycle + stepTime / 2).
				LOCAL aimEnd IS simAim(solution, sinceCycle + stepTime).
				LOCAL upDir IS shipPosition:NORMALIZED.
				LOCAL forwardDir IS VCRS(orbitAim["Normal"], upDir):NORMALIZED.
				LOCAL pitchNow IS 90 - VANG(upDir, aimStart).
				IF startAccel > 0 {
					SET highestAccel TO MAX(highestAccel, startAccel).
					SET lowestPitch TO MIN(lowestPitch, pitchNow).
					SET highestPitch TO MAX(highestPitch, pitchNow).
					IF turnTime < 0 {
						SET turnTime TO elapsed.
						SET firstPush TO aimStart.
						SET turnAngle TO VANG(startAim, aimStart).
						SET turnAllowed TO turnAllowance + turnPerSecond * elapsed.
						IF turnAngle > turnAllowed {
							SET failure TO "turn too large".
							SET excess TO turnAngle - turnAllowed.
							SET finished TO TRUE.
						} ELSE IF stopAfterTurn {
							SET failure TO "predicted swing too large".
							SET finished TO TRUE.
						}
					}
					SET burnSwing TO MAX(burnSwing, VANG(firstPush, aimStart)).
					// a flight this far over is not worth flying to the end. Guidance has most likely lost its way, which a
					// later handoff may avoid
					IF burnSwing > maxBurnSwing + 45 AND NOT finished {
						SET failure TO "guidance swung away".
						SET excess TO burnSwing - maxBurnSwing.
						SET finished TO TRUE.
					}
				}
				IF elapsed - lastRow >= 5 AND NOT finished {
					SET lastRow TO elapsed.
					rowList:ADD(flightLogRow(LIST(runNumber, tryNumber, "Fly", elapsed, solution["Tgo"] - sinceCycle, solution["Vgo"]:MAG,
						90 - VANG(upDir, solution["Lambda"]), pitchNow,
						ARCTAN2(VDOT(aimStart, orbitAim["Normal"]), VDOT(aimStart, forwardDir)), "", solution["Margin"],
						shipPosition:MAG - bodyRadius, VDOT(shipVelocity, upDir), VDOT(shipVelocity, forwardDir), flightLogElapsed(logContext)))).
				}
				// fourth order Runge-Kutta step
				LOCAL k1Velocity IS burnGravity(shipPosition, bodyMu) + aimStart * startAccel.
				LOCAL k2Position IS shipVelocity + k1Velocity * (stepTime / 2).
				LOCAL k2Velocity IS burnGravity(shipPosition + shipVelocity * (stepTime / 2), bodyMu) + aimMiddle * middleAccel.
				LOCAL k3Position IS shipVelocity + k2Velocity * (stepTime / 2).
				LOCAL k3Velocity IS burnGravity(shipPosition + k2Position * (stepTime / 2), bodyMu) + aimMiddle * middleAccel.
				LOCAL k4Position IS shipVelocity + k3Velocity * stepTime.
				LOCAL k4Velocity IS burnGravity(shipPosition + k3Position * stepTime, bodyMu) + aimEnd * endAccel.
				LOCAL newPosition IS shipPosition + (shipVelocity + k2Position * 2 + k3Position * 2 + k4Position) * (stepTime / 6).
				LOCAL newVelocity IS shipVelocity + (k1Velocity + k2Velocity * 2 + k3Velocity * 2 + k4Velocity) * (stepTime / 6).
				// cut off when the angular momentum reaches its target
				LOCAL oldMomentum IS shipPosition:MAG * VDOT(shipVelocity, forwardDir).
				LOCAL newMomentum IS newPosition:MAG * VDOT(newVelocity, VCRS(orbitAim["Normal"], newPosition:NORMALIZED):NORMALIZED).
				IF newMomentum >= goalMomentum AND startAccel > 0 {
					LOCAL stepShare IS 1.
					IF newMomentum > oldMomentum SET stepShare TO MAX(0, MIN(1, (goalMomentum - oldMomentum) / (newMomentum - oldMomentum))).
					SET shipPosition TO shipPosition + (newPosition - shipPosition) * stepShare.
					SET shipVelocity TO shipVelocity + (newVelocity - shipVelocity) * stepShare.
					SET elapsed TO elapsed + stepTime * stepShare.
					SET finalMass TO simPhaseMass(phase, timeInPhase + stepTime * stepShare).
					SET cutoffPhase TO phaseIndex.
					SET cutoffInto TO timeInPhase + stepTime * stepShare.
					SET finished TO TRUE.
				} ELSE {
					SET shipPosition TO newPosition.
					SET shipVelocity TO newVelocity.
					SET elapsed TO elapsed + stepTime.
					SET sinceCycle TO sinceCycle + stepTime.
					SET timeInPhase TO timeInPhase + stepTime.
					// velocity gained from thrust, by Simpson's rule
					SET thrustGain TO thrustGain + (aimStart * startAccel + aimMiddle * (4 * middleAccel) + aimEnd * endAccel) * (stepTime / 6).
					SET finalMass TO simPhaseMass(phase, timeInPhase).
					IF timeInPhase >= phase["Duration"] - 0.001 {
						SET phaseIndex TO phaseIndex + 1.
						SET timeInPhase TO 0.
					}
					SET lowestAltitude TO MIN(lowestAltitude, shipPosition:MAG - bodyRadius).
					IF shipPosition:MAG - bodyRadius < startPosition:MAG - bodyRadius - 2000 {
						SET failure TO "path drops back down".
						SET finished TO TRUE.
					}
					IF elapsed > 2000 {
						SET failure TO "no cutoff".
						SET finished TO TRUE.
					}
				}
			}
		}
	}
	LOCAL upDir IS shipPosition:NORMALIZED.
	LOCAL altitudeError IS shipPosition:MAG - orbitAim["Radius"].
	LOCAL verticalError IS VDOT(shipVelocity, upDir).
	LOCAL speedError IS VXCL(upDir, shipVelocity):MAG - orbitAim["Speed"].
	IF failure = "" AND (ABS(altitudeError) > 500 OR ABS(verticalError) > 5 OR ABS(speedError) > 5) SET failure TO "missed the orbit".
	IF failure = "" AND burnSwing > maxBurnSwing {
		SET failure TO "swing too large".
		SET excess TO burnSwing - maxBurnSwing.
	}
	burnLogFlush(guidancePath, rowList, TRUE).
	RETURN LEXICON("Error", failure, "CutoffTime", elapsed, "AltitudeError", altitudeError, "VerticalError", verticalError,
		"SpeedError", speedError, "PlaneError", VDOT(shipPosition, orbitAim["Normal"]), "LowestPitch", lowestPitch,
		"HighestPitch", highestPitch, "HighestAccel", highestAccel, "LowestAltitude", lowestAltitude, "FinalMass", finalMass,
		"Turn", turnAngle, "TurnAllowed", turnAllowed, "TurnTime", turnTime, "BurnSwing", burnSwing, "Excess", excess,
		"CutoffPhase", cutoffPhase, "CutoffInto", cutoffInto).
}

// ---------------------------------------------------------------- the ascent
LOCAL padPosition IS V(0, 0, 0).
LOCAL padVelocity IS V(0, 0, 0).
LOCAL airSpinAxis IS V(0, 1, 0).		// the rotation of the body and its air, rad/s
LOCAL padAltitude IS 0.
LOCAL eastDir IS V(0, 0, 0).
LOCAL northDir IS V(0, 0, 0).
LOCAL inertialDir IS V(0, 0, 0).		// the horizontal direction of the target plane at the pad
LOCAL orbitGoal IS LEXICON().
LOCAL dragArea IS 0.
LOCAL headingGuess IS 0.				// degrees, the compass direction of the next kick
LOCAL runCounter IS 0.
LOCAL coastPossible IS FALSE.		// whether the ship has a separation that an extra coast could follow
LOCAL coastStep IS 10.				// s, the first step of the search around the best coast, set from the orbit period
LOCAL transferMode IS FALSE.			// whether the insertion is through a transfer orbit (see the top of the script)

// The orbit that guidance cuts the engines in: the target orbit, or the low point of a transfer orbit up to it
LOCAL FUNCTION simBurnAim {
	IF NOT transferMode RETURN orbitGoal.
	LOCAL lowRadius IS bodyRadius + atmosphereHeight + transferLowPoint.
	LOCAL highRadius IS orbitGoal["Radius"].
	RETURN LEXICON("Radius", lowRadius, "Speed", SQRT(2 * bodyMu * highRadius / (lowRadius * (lowRadius + highRadius))),
		"Normal", orbitGoal["Normal"]).
}

// the delta V of the burn at the apoapsis of the transfer orbit that makes it the target orbit, 0 for a direct insertion
LOCAL FUNCTION simCircDeltaV {
	IF NOT transferMode RETURN 0.
	LOCAL lowRadius IS bodyRadius + atmosphereHeight + transferLowPoint.
	LOCAL highRadius IS orbitGoal["Radius"].
	RETURN SQRT(bodyMu / highRadius) - SQRT(2 * bodyMu * lowRadius / (highRadius * (lowRadius + highRadius))).
}

// linear interpolation in lists sorted by the first, holding the end values
LOCAL FUNCTION simInterpolate {
	PARAMETER keyList, valueList, wanted.
	IF wanted <= keyList[0] RETURN valueList[0].
	IF wanted >= keyList[keyList:LENGTH - 1] RETURN valueList[valueList:LENGTH - 1].
	LOCAL lowIndex IS 0.
	LOCAL highIndex IS keyList:LENGTH - 1.
	UNTIL highIndex - lowIndex <= 1 {
		LOCAL middleIndex IS FLOOR((lowIndex + highIndex) / 2).
		IF keyList[middleIndex] <= wanted SET lowIndex TO middleIndex.
		ELSE SET highIndex TO middleIndex.
	}
	LOCAL span IS keyList[highIndex] - keyList[lowIndex].
	IF span <= 0 RETURN valueList[lowIndex].
	RETURN valueList[lowIndex] + (valueList[highIndex] - valueList[lowIndex]) * (wanted - keyList[lowIndex]) / span.
}

LOCAL FUNCTION simApoapsis {
	PARAMETER shipPosition, shipVelocity.
	LOCAL radiusNow IS shipPosition:MAG.
	LOCAL energy IS shipVelocity:SQRMAGNITUDE / 2 - bodyMu / radiusNow.
	IF energy >= 0 RETURN -1.
	LOCAL semiMajor IS -bodyMu / (2 * energy).
	LOCAL momentum IS VCRS(shipPosition, shipVelocity):MAG.
	LOCAL shape IS SQRT(MAX(0, 1 - momentum * momentum / (bodyMu * semiMajor))).
	RETURN semiMajor * (1 + shape) - bodyRadius.
}

// the state as the ship leaves the pad: engines lit in earlier stagings have burned some of their propellant by then
LOCAL FUNCTION simPadState {
	LOCAL padState IS vehicleNewState(vehicle, padPosition, padVelocity, liftoffStage).
	LOCAL clusterIndex IS 0.
	UNTIL clusterIndex >= clusters:LENGTH {
		LOCAL cluster IS clusters[clusterIndex].
		IF cluster["Liftoff"] AND cluster["Ignition"] > liftoffStage {
			LOCAL tankIndex IS vehicleTank(padState, cluster).
			IF tankIndex >= 0 SET padState["Fuel"][tankIndex] TO MAX(0, padState["Fuel"][tankIndex] - cluster["Flow"] * padStagingTime * (cluster["Ignition"] - liftoffStage)).
		}
		SET clusterIndex TO clusterIndex + 1.
	}
	RETURN padState.
}

// A flight is a lexicon of "State" (see vehicleNewState), "Result" (what happened, see simNewFlight), "Phase" ("Vertical",
// "Kick", "Hold" or "Prograde"), "KickEnd" and "LastRow" (s), "KickDir", "Errors" (a lexicon of "KickError" degrees,
// "Thrust" factor and "Drag" factor), "Path" (the planned path, a lexicon of "Speed" and "Angle" lists, which prograde
// flight corrects toward if they are not empty), "Separated" (whether a separation that a coast could follow has
// happened), "Separation" (the clusters that it lit), "StopAtDirect" and "Snapshots" (copies of the flight at the places
// where guidance could take over: "Direct", where the air is first thin enough, and "Coast", at the separation)
LOCAL FUNCTION simNewFlight {
	PARAMETER kickAngle, climbSpeed, errors, plannedPath.
	// the compass heading uses the pad's north and east as read at the start (yaw_for would use the axes of this moment)
	LOCAL kickDir IS northDir * COS(headingGuess) + eastDir * SIN(headingGuess).
	LOCAL result IS LEXICON("Run", 0, "AscentRun", 0, "Label", "", "Kick", kickAngle, "Coast", -2, "ClimbSpeed", climbSpeed,
		"Heading", headingGuess, "HeadingTurn", 0,
		"Flown", TRUE, "Success", FALSE, "Reason", "", "KickStart", -1, "ProgradeFrom", -1,
		"TimedOut", FALSE, "MaxQ", 0, "MaxQTime", 0, "MaxSide", 0, "MaxOffset", 0, "MaxAccel", 0, "MaxExcess", 0, "Stagings", 0,
		"FirstStaging", -1, "Tries", 0, "StrongEnough", FALSE,"HandoffTime", "", "HandoffAltitude", "", "SurfaceSpeed", "", "PathAngle", "",
		"VerticalSpeed", "", "HorizontalSpeed", "", "Apoapsis", "", "HandoffQ", "", "HandoffSide", "",
		"PlaneDistance", "", "PlaneSpeed", "", "Passes", "", "Tgo", "", "FirstPitch", "", "Swing", "", "Margin", "",
		"CutoffTime", "", "AltitudeError", "", "VerticalError", "", "SpeedError", "", "LowestPitch", "",
		"FinalPlane", "", "Turn", "", "TurnTime", "", "TurnAllowed", "", "BurnSwing", "", "Excess", 0, "CoastStage", -1,
		"FinalMass", 0, "ComputeTime", 0, "RealStart", 0, "RealComputeTime", 0,
		"Transfer", transferMode, "CircDeltaV", 0, "CutoffMass", "", "CircAccel", 0,
		"PathSpeed", LIST(), "PathAngles", LIST()).
	RETURN LEXICON("State", simPadState(), "Result", result, "Phase", "Vertical", "KickEnd", 0,
		"LastRow", -100, "KickDir", kickDir, "Errors", errors, "Path", plannedPath, "Separated", FALSE, "Separation", LIST(),
		"StopAtDirect", FALSE, "Snapshots", LEXICON()).
}

// a copy of a flight that can be flown on without changing the one it was made from
LOCAL FUNCTION simCopyFlight {
	PARAMETER source.
	LOCAL stateCopy IS source["State"]:COPY().
	FOR listKey IN LIST("Fuel", "Lit", "StartAt", "Separation") SET stateCopy[listKey] TO stateCopy[listKey]:COPY().
	LOCAL resultCopy IS source["Result"]:COPY().
	FOR listKey IN LIST("PathSpeed", "PathAngles") SET resultCopy[listKey] TO resultCopy[listKey]:COPY().
	LOCAL flightCopy IS source:COPY().
	SET flightCopy["State"] TO stateCopy.
	SET flightCopy["Result"] TO resultCopy.
	SET flightCopy["Separation"] TO source["Separation"]:COPY().
	SET flightCopy["Snapshots"] TO LEXICON().
	RETURN flightCopy.
}

// how the takeover of a plan is written in messages
LOCAL FUNCTION simCoastText {
	PARAMETER coastMode.
	IF coastMode < 0 RETURN "early takeover".
	RETURN "takeover after separation, " + coastMode + " s coast".
}

// adds a flight to the candidate log, and prints how it ended
LOCAL FUNCTION simLogResult {
	PARAMETER result.
	flightLogWrite(flightLogRow(LIST(result["Run"], result["AscentRun"], result["Label"], result["Kick"], result["Coast"], result["ClimbSpeed"],
		result["Heading"], result["Success"], result["Reason"], result["KickStart"], result["ProgradeFrom"], result["TimedOut"],
		result["MaxQ"] / 1000, result["MaxQTime"], result["MaxSide"] / 1000, result["MaxOffset"], result["MaxAccel"],
		result["Stagings"], result["FirstStaging"], result["Tries"], result["HandoffTime"], result["HandoffAltitude"],
		result["SurfaceSpeed"], result["PathAngle"], result["VerticalSpeed"], result["HorizontalSpeed"], result["Apoapsis"],
		result["HandoffQ"], result["HandoffSide"], result["PlaneDistance"], result["PlaneSpeed"], result["Passes"],
		result["Tgo"], result["FirstPitch"], result["Swing"], result["Margin"], result["Turn"], result["TurnTime"],
		result["TurnAllowed"], result["BurnSwing"], result["CutoffTime"], result["AltitudeError"], result["VerticalError"],
		result["SpeedError"], result["LowestPitch"], result["FinalPlane"], result["FinalMass"], result["ComputeTime"],
		result["RealStart"], result["RealComputeTime"], result["Transfer"], result["CircDeltaV"], result["CutoffMass"])), candidatePath).
	LOCAL outcomeText IS result["Reason"].
	IF result["Success"] SET outcomeText TO ROUND(result["FinalMass"] / 1000, 2) + " t, turn " + ROUND(result["Turn"]) +
		", swing " + ROUND(result["BurnSwing"]).
	LOCAL planText IS "kick " + ROUND(result["Kick"], 2).
	IF result["Coast"] > -2 SET planText TO planText + ", " + simCoastText(result["Coast"]).
	flightLogReport(logContext, "Run " + result["Run"] + " " + planText + ": " + outcomeText + " (" + realTimeToString(result["RealComputeTime"]) + ")").
}

// Flies a flight on from where it is. coastMode says how far:
//		-2			the ascent only: no guidance, and copies of the flight are kept where guidance could take over
//		-1			early takeover: guidance takes over as soon as the air is thin enough (without air, from the end of the
//					vertical climb on)
//		0 or more	takeover after separation: the flight is a copy made at the separation. The engines that it lit light this
//					much later than usual (the coast), and guidance takes over once the air is thin enough (at once, without air)
// Returns the flight's result. "Success" is TRUE if it reached the orbit within the limits
LOCAL FUNCTION simFly {
	PARAMETER flight, coastMode, runLabel.
	LOCAL ascentOnly IS coastMode < -1.
	SET runCounter TO runCounter + 1.
	LOCAL runNumber IS runCounter.
	LOCAL runStart IS TIME:SECONDS.
	LOCAL runRealStart IS flightLogElapsed(logContext).
	LOCAL flightState IS flight["State"].
	LOCAL result IS flight["Result"].
	SET result["Run"] TO runNumber.
	SET result["Label"] TO runLabel.
	SET result["Coast"] TO coastMode.
	SET result["RealStart"] TO runRealStart.
	IF ascentOnly SET result["AscentRun"] TO runNumber.
	LOCAL kickDir IS flight["KickDir"].
	LOCAL flightEnvironment IS flightSimEnvironment(bodyRadius, bodyMu, airModel, airSpinAxis, dragArea, settings["MaxG"] * g_0).
	LOCAL errors IS flight["Errors"].
	LOCAL plannedPath IS flight["Path"].
	LOCAL kickAngle IS result["Kick"].
	LOCAL climbSpeed IS result["ClimbSpeed"].
	LOCAL flightPhase IS flight["Phase"].
	LOCAL kickEnd IS flight["KickEnd"].
	LOCAL lastRow IS flight["LastRow"].
	IF coastMode > 0 {
		FOR clusterIndex IN flight["Separation"] SET flightState["StartAt"][clusterIndex] TO flightState["StartAt"][clusterIndex] + coastMode.
	}
	LOCAL rowList IS LIST().
	LOCAL nextTry IS 0.
	LOCAL lastTurnExcess IS -1.		// degrees over the turn limit at the attempt before, -1 if that was not its trouble
	LOCAL lastReason IS "never low enough in dynamic pressure".
	LOCAL finished IS FALSE.

	UNTIL finished {
		vehicleStaging(vehicle, flightState).
		LOCAL air IS flightSimAir(flightEnvironment, flightState).
		LOCAL shipPosition IS air["Position"].
		LOCAL shipVelocity IS air["Velocity"].
		LOCAL now IS flightState["Clock"].
		LOCAL upDir IS air["Up"].
		LOCAL heightNow IS air["Height"].
		LOCAL airVelocity IS air["AirVelocity"].
		LOCAL relativeSpeed IS air["Speed"].
		LOCAL airDensity IS air["Density"].
		LOCAL airLoad IS air["Load"].
		IF airLoad > result["MaxQ"] {
			SET result["MaxQ"] TO airLoad.
			SET result["MaxQTime"] TO now.
		}
		LOCAL kickHorizontal IS VXCL(upDir, kickDir):NORMALIZED.
		// the elevation of surface prograde, above 90 degrees if it leans away from the kick
		LOCAL progradeElevation IS 90.
		IF relativeSpeed > 1 SET progradeElevation TO ARCTAN2(VDOT(airVelocity, upDir), VDOT(airVelocity, kickHorizontal)).

		// changes of phase
		IF flightPhase = "Vertical" AND relativeSpeed >= climbSpeed AND heightNow - padAltitude >= clearanceHeight {
			SET flightPhase TO "Kick".
			SET result["KickStart"] TO now.
		}
		LOCAL wantedKick IS kickAngle + errors["KickError"].
		LOCAL noseElevation IS 90.
		IF flightPhase = "Kick" {
			SET noseElevation TO MAX(90 - kickRate * (now - result["KickStart"]), 90 - wantedKick).
			IF noseElevation <= 90 - wantedKick + 0.000001 {
				SET flightPhase TO "Hold".
				SET kickEnd TO now.
			}
		}
		IF flightPhase = "Hold" {
			SET noseElevation TO 90 - wantedKick.
			IF progradeElevation <= noseElevation AND relativeSpeed > 1 SET flightPhase TO "Prograde".
			ELSE IF now - kickEnd >= holdTimeout {
				SET flightPhase TO "Prograde".
				SET result["TimedOut"] TO TRUE.
			}
			IF flightPhase = "Prograde" SET result["ProgradeFrom"] TO now.
		}

		// a separation whose engines could be lit later
		IF flightState["Separation"]:LENGTH > 0 {
			IF NOT flight["Separated"] AND flightPhase = "Prograde" AND airLoad < coastMaxQ {
				SET flight["Separated"] TO TRUE.
				// the stage number of the staging that lights those engines
				SET result["CoastStage"] TO clusters[flightState["Separation"][0]]["Ignition"].
				// a flight that is to take over without a coast flies on past the separation, until the air is thin
				IF ascentOnly AND coastPossible AND NOT flight["StopAtDirect"] {
					SET flight["Separation"] TO flightState["Separation"]:COPY().
					SET flight["Phase"] TO flightPhase.
					SET flight["KickEnd"] TO kickEnd.
					SET flight["LastRow"] TO lastRow.
					flight["Snapshots"]:ADD("Coast", simCopyFlight(flight)).
					SET finished TO TRUE.
				}
			}
			flightState["Separation"]:CLEAR().
		}

		// where guidance could take over, or does
		LOCAL lowPressure IS NOT hasAtmosphere.
		IF hasAtmosphere SET lowPressure TO airLoad < handoffQ AND airLoad < 0.8 * result["MaxQ"].
		LOCAL handoffNow IS FALSE.
		// (without an atmosphere there is no need to wait for surface prograde: any time after the vertical climb will do)
		IF NOT finished AND (flightPhase = "Prograde" OR (NOT hasAtmosphere AND flightPhase <> "Vertical")) AND lowPressure {
			IF ascentOnly {
				IF NOT flight["Snapshots"]:HASKEY("Direct") {
					SET flight["Phase"] TO flightPhase.
					SET flight["KickEnd"] TO kickEnd.
					SET flight["LastRow"] TO lastRow.
					flight["Snapshots"]:ADD("Direct", simCopyFlight(flight)).
					IF flight["StopAtDirect"] OR NOT coastPossible SET finished TO TRUE.
				}
			} ELSE SET handoffNow TO now >= nextTry AND (coastMode < 0 OR flight["Separated"]).
		}

		// the engines, the throttle that holds the g limit, and drag as an acceleration for each m/s of airspeed (libraryFlightSim.ks)
		LOCAL forces IS flightSimPower(flightEnvironment, vehicle, flightState, air, errors).
		LOCAL engineSet IS forces["Engines"].
		LOCAL currentMass IS forces["Mass"].
		LOCAL dragScale IS forces["DragScale"].
		LOCAL throttleSetting IS forces["Throttle"].
		LOCAL totalThrust IS forces["Thrust"].
		LOCAL drawRate IS forces["DrawRate"].

		// the time step, cut short at the next tank running dry or engine starting
		LOCAL stepTime IS 2.
		IF flightPhase <> "Prograde" SET stepTime TO 0.5.
		ELSE IF relativeSpeed < 200 SET stepTime TO 1.
		SET stepTime TO MIN(stepTime, forces["StepLimit"]).

		// the direction of thrust
		LOCAL offsetAngle IS 0.
		LOCAL aimDir IS upDir.
		IF flightPhase = "Kick" OR flightPhase = "Hold" {
			SET aimDir TO upDir * SIN(noseElevation) + kickHorizontal * COS(noseElevation).
		} ELSE IF flightPhase = "Prograde" {
			// The nose stays over the kick heading, at the elevation of surface prograde in that plane (see the flight loop)
			LOCAL sideAngle IS 0.
			IF relativeSpeed > 1 SET sideAngle TO ABS(ARCSIN(MAX(-1, MIN(1, VDOT(airVelocity, VCRS(upDir, kickHorizontal):NORMALIZED) / relativeSpeed)))).
			// corrections toward the planned path, while there is thrust
			IF plannedPath["Speed"]:LENGTH > 1 AND totalThrust > 0 {
				LOCAL plannedAngle IS simInterpolate(plannedPath["Speed"], plannedPath["Angle"], relativeSpeed).
				LOCAL offsetCap IS maxOffset.
				IF airLoad > sideLoadLimit SET offsetCap TO MIN(maxOffset, ARCSIN(sideLoadLimit / airLoad)).
				// the angle to the side takes up part of what is allowed off prograde
				SET offsetCap TO SQRT(MAX(0, offsetCap * offsetCap - sideAngle * sideAngle)).
				SET offsetAngle TO MAX(-offsetCap, MIN(offsetCap, correctionGain * (plannedAngle - progradeElevation))).
				// no offset just before the first tank to be dropped runs dry
				LOCAL firstTank IS groups:LENGTH.
				FOR tankIndex IN drawRate:KEYS SET firstTank TO MIN(firstTank, tankIndex).
				IF firstTank < groups:LENGTH {
					IF drawRate[firstTank] > 0 {
						IF flightState["Fuel"][firstTank] / drawRate[firstTank] < 3 SET offsetAngle TO 0.
					}
				}
			}
			SET noseElevation TO progradeElevation + offsetAngle.
			SET aimDir TO upDir * SIN(noseElevation) + kickHorizontal * COS(noseElevation).
		}
		LOCAL attackAngle IS 0.
		IF relativeSpeed > 10 SET attackAngle TO VANG(aimDir, airVelocity).
		LOCAL sideLoad IS airLoad * SIN(MIN(attackAngle, 90)).
		SET result["MaxSide"] TO MAX(result["MaxSide"], sideLoad).
		IF sideLoad > maxSideLoad AND NOT finished {
			SET lastReason TO "side load too high".
			SET finished TO TRUE.
		}
		SET result["MaxOffset"] TO MAX(result["MaxOffset"], ABS(offsetAngle)).
		// what is felt on board: everything but gravity
		LOCAL feltAccel IS flightSimFelt(forces, air, aimDir).
		SET result["MaxAccel"] TO MAX(result["MaxAccel"], feltAccel / g_0).
		SET result["MaxExcess"] TO MAX(result["MaxExcess"], (feltAccel - settings["MaxG"] * g_0) / g_0).

		// the planned path: surface speed against flight path angle, in prograde flight
		IF flightPhase = "Prograde" AND plannedPath["Speed"]:LENGTH = 0 {
			LOCAL addSample IS result["PathSpeed"]:LENGTH = 0.
			IF NOT addSample SET addSample TO relativeSpeed > result["PathSpeed"][result["PathSpeed"]:LENGTH - 1] + 5.
			IF addSample {
				result["PathSpeed"]:ADD(relativeSpeed).
				result["PathAngles"]:ADD(progradeElevation).
			}
		}

		IF now - lastRow >= flightLogInterval - 0.001 AND NOT finished {
			SET lastRow TO now.
			rowList:ADD(flightLogRow(LIST(runNumber, ROUND(now, 2), flightPhase, flightState["StageNumber"], ROUND(heightNow, 1),
				ROUND(relativeSpeed, 2), ROUND(VDOT(shipVelocity, upDir), 2), ROUND(VXCL(upDir, shipVelocity):MAG, 2),
				ROUND(noseElevation, 3), ROUND(progradeElevation, 3), ROUND(offsetAngle, 3), ROUND(airLoad / 1000, 4),
				ROUND(sideLoad / 1000, 4), ROUND(currentMass, 1), ROUND(totalThrust / 1000, 2), ROUND(throttleSetting, 4),
				ROUND(totalThrust / currentMass, 3), ROUND(feltAccel / g_0, 4), ROUND(settings["MaxG"], 3),
				ROUND(VDOT(shipPosition, orbitGoal["Normal"]), 1),
				ROUND(VDOT(shipVelocity, orbitGoal["Normal"]), 2), ROUND(simApoapsis(shipPosition, shipVelocity)), flightLogElapsed(logContext)))).
		}

		// the handoff
		IF handoffNow {
			SET result["Tries"] TO result["Tries"] + 1.
			SET nextTry TO now + coastStep.
			// real time taken by each part of the attempt, for the handoff log
			LOCAL tryStart IS flightLogElapsed(logContext).
			LOCAL phaseList IS vehiclePhases(vehicle, flightState, settings["MaxG"] * g_0, settings["LimitStep"]).
			simLogPhases(phaseList, now, runNumber, result["Tries"]).
			LOCAL phasesDone IS flightLogElapsed(logContext).
			LOCAL burnAim IS simBurnAim().
			LOCAL converged IS simConverge(phaseList, shipPosition, shipVelocity, burnAim, runNumber, result["Tries"]).
			LOCAL settleDone IS flightLogElapsed(logContext).
			// whether the engines left could make it at all, for giving up on a ship that has no plan (see simSearch)
			LOCAL strength IS simTooWeak(phaseList, shipPosition, shipVelocity, burnAim).
			IF NOT strength["Weak"] SET result["StrongEnough"] TO TRUE.
			ELSE IF strength["Burn"] / strength["Aloft"] < leastShortfall["Ratio"] {
				SET leastShortfall["Ratio"] TO strength["Burn"] / strength["Aloft"].
				SET leastShortfall["Burn"] TO strength["Burn"].
				SET leastShortfall["Aloft"] TO strength["Aloft"].
			}
			LOCAL flightTook IS "".
			LOCAL solution IS converged["Solution"].
			SET result["HandoffTime"] TO now.
			SET result["HandoffAltitude"] TO heightNow.
			SET result["SurfaceSpeed"] TO relativeSpeed.
			SET result["PathAngle"] TO progradeElevation.
			SET result["VerticalSpeed"] TO VDOT(shipVelocity, upDir).
			SET result["HorizontalSpeed"] TO VXCL(upDir, shipVelocity):MAG.
			SET result["Apoapsis"] TO simApoapsis(shipPosition, shipVelocity).
			SET result["HandoffQ"] TO airLoad.
			SET result["PlaneDistance"] TO VDOT(shipPosition, orbitGoal["Normal"]).
			SET result["PlaneSpeed"] TO VDOT(shipVelocity, orbitGoal["Normal"]).
			SET result["Passes"] TO converged["Passes"].
			// what an earlier attempt found does not belong to this one
			FOR tryKey IN LIST("Tgo", "Margin", "FirstPitch", "Swing", "HandoffSide", "CutoffTime", "AltitudeError",
				"VerticalError", "SpeedError", "LowestPitch", "FinalPlane", "Turn", "TurnTime", "TurnAllowed", "BurnSwing") SET result[tryKey] TO "".
			SET result["Excess"] TO 0.
			SET result["HeadingTurn"] TO 0.
			LOCAL tryMass IS "".
			SET lastReason TO converged["Error"].
			IF lastReason = "" {
				LOCAL firstAim IS simAim(solution, 0).
				SET result["Tgo"] TO solution["Tgo"].
				// with a transfer orbit, what is left over has to cover the circularization burn too
				SET result["CircDeltaV"] TO simCircDeltaV().
				SET result["Margin"] TO solution["Margin"] - result["CircDeltaV"].
				SET result["FirstPitch"] TO 90 - VANG(upDir, firstAim).
				SET result["Swing"] TO VANG(firstAim, simAim(solution, solution["Tgo"])).
				SET result["HandoffSide"] TO airLoad * SIN(MIN(VANG(firstAim, airVelocity), 90)).
				// how those two distances from the plane would change for each radian that the kick heading were turned further
				// from north toward east: the speed over the ground, and the distance covered over it, along the part of that
				// turn that is out of the plane
				LOCAL turnedWay IS VDOT(eastDir * COS(result["Heading"]) - northDir * SIN(result["Heading"]), orbitGoal["Normal"]).
				LOCAL padNow IS padPosition + VCRS(airSpinAxis, padPosition) * now.
				SET result["HeadingTurn"] TO simHeadingTurn(phaseList, solution["Tgo"], result["PlaneDistance"], result["PlaneSpeed"],
					VXCL(upDir, shipPosition - padNow):MAG * turnedWay, VXCL(upDir, airVelocity):MAG * turnedWay,
					VDOT(airVelocity, orbitGoal["Normal"]), VXCL(upDir, airVelocity):MAG).
				IF result["Margin"] < 0 SET lastReason TO "not enough delta V".
				ELSE IF result["HandoffSide"] > handoffSideLimit SET lastReason TO "side load at handoff too high".
			}
			IF lastReason = "" {
				LOCAL hopeless IS NOT transferMode AND result["Swing"] > swingSkip.
				LOCAL flown IS simVerify(phaseList, shipPosition, shipVelocity, aimDir, solution, burnAim, runNumber, result["Tries"], hopeless).
				SET flightTook TO ROUND(flightLogElapsed(logContext) - settleDone, 3).
				SET lastReason TO flown["Error"].
				// guidance holds the limit through its phases, apart from those of constant thrust
				SET result["MaxAccel"] TO MAX(result["MaxAccel"], flown["HighestAccel"] / g_0).
				SET result["MaxExcess"] TO MAX(result["MaxExcess"], (flown["HighestAccel"] - settings["MaxG"] * g_0) / g_0).
				SET result["CutoffTime"] TO now + flown["CutoffTime"].
				SET result["AltitudeError"] TO flown["AltitudeError"].
				SET result["VerticalError"] TO flown["VerticalError"].
				SET result["SpeedError"] TO flown["SpeedError"].
				SET result["LowestPitch"] TO flown["LowestPitch"].
				SET result["FinalPlane"] TO flown["PlaneError"].
				SET result["Turn"] TO flown["Turn"].
				SET result["TurnTime"] TO flown["TurnTime"].
				SET result["TurnAllowed"] TO flown["TurnAllowed"].
				SET result["BurnSwing"] TO flown["BurnSwing"].
				SET result["Excess"] TO flown["Excess"].
				SET tryMass TO flown["FinalMass"].
				LOCAL orbitMass IS flown["FinalMass"].
				IF lastReason = "" AND transferMode {
					// the engines that are cut here have to start again for the burn at the apoapsis
					IF NOT phaseList[flown["CutoffPhase"]]["Restart"] SET lastReason TO "engines cannot start again".
					ELSE {
						LOCAL secondBurn IS simAfterBurn(phaseList, flown["CutoffPhase"], flown["CutoffInto"], flown["FinalMass"], result["CircDeltaV"]).
						IF secondBurn["Mass"] < 0 SET lastReason TO "not enough delta V".
						ELSE {
							SET orbitMass TO secondBurn["Mass"].
							SET result["CircAccel"] TO secondBurn["Accel"].
							SET result["CutoffMass"] TO flown["FinalMass"].
						}
					}
				}
				IF lastReason = "" {
					SET result["Success"] TO TRUE.
					SET result["FinalMass"] TO orbitMass.
					SET finished TO TRUE.
				}
			}
			// every attempt is recorded, with why it was turned down
			LOCAL outcome IS lastReason.
			IF outcome = "" SET outcome TO "reached orbit".
			flightLogWrite(flightLogRow(LIST(runNumber, kickAngle, coastMode, result["Tries"], now, heightNow, airLoad, relativeSpeed,
				progradeElevation, result["VerticalSpeed"], result["HorizontalSpeed"], result["Apoapsis"], result["Passes"],
				result["Tgo"], result["FirstPitch"], result["Swing"], result["Margin"], result["HandoffSide"], result["Turn"],
				result["TurnTime"], result["BurnSwing"], result["CutoffTime"], result["AltitudeError"], result["VerticalError"],
				result["SpeedError"], tryMass, outcome, tryStart, ROUND(phasesDone - tryStart, 3),
				ROUND(settleDone - phasesDone, 3), flightTook)), handoffPath).
			// with a coast, a flight that reached orbit over a limit, or asked for too large a turn, is not tried again: a
			// later takeover has less time to turn. Without one, turns can get smaller later, but a turn that is no nearer
			// to its limit than at the attempt before is not going to make it
			IF coastMode < 0 {
				IF result["Tries"] >= directTries SET finished TO TRUE.
				IF lastReason = "turn too large" {
					IF lastTurnExcess >= 0 AND result["Excess"] >= lastTurnExcess SET finished TO TRUE.
					SET lastTurnExcess TO result["Excess"].
				} ELSE SET lastTurnExcess TO -1.
			} ELSE IF result["Tries"] >= handoffTries OR lastReason = "turn too large" OR lastReason = "swing too large" OR lastReason = "predicted swing too large" SET finished TO TRUE.
			// a later takeover would cut the same engines
			IF lastReason = "engines cannot start again" SET finished TO TRUE.
		}

		// one midpoint integration step
		IF NOT finished {
			LOCAL aimMode IS "Fixed".
			IF flightPhase = "Prograde" SET aimMode TO "Prograde".
			ELSE IF flightPhase = "Vertical" SET aimMode TO "Radial".
			flightSimAdvance(flightEnvironment, flightState, air, forces, aimDir, aimMode, offsetAngle, errors["Drag"], stepTime).

			LOCAL newHeight IS flightState["Position"]:MAG - bodyRadius.
			IF newHeight < padAltitude - 5 {
				SET lastReason TO "hits the ground".
				SET finished TO TRUE.
			} ELSE IF now > 30 AND flightPhase = "Prograde" AND VDOT(flightState["Velocity"], flightState["Position"]:NORMALIZED) < 0 {
				IF result["Tries"] = 0 SET lastReason TO "starts descending".
				SET finished TO TRUE.
			} ELSE IF totalThrust <= 0 AND NOT engineSet["Pending"] AND now > 1 {
				IF result["Tries"] = 0 SET lastReason TO "out of propellant before the handoff".
				SET finished TO TRUE.
			} ELSE IF totalThrust < currentMass * surfaceGravity AND flightPhase = "Vertical" AND now > 15 {
				SET lastReason TO "cannot lift off".
				SET finished TO TRUE.
			} ELSE IF now > 1500 {
				SET finished TO TRUE.
			}
			IF abortKeyPressed() {
				SET lastReason TO "aborted".
				SET finished TO TRUE.
			}
		}
	}
	IF NOT result["Success"] AND NOT ascentOnly SET result["Reason"] TO lastReason.
	SET result["Stagings"] TO flightState["Stagings"].
	SET result["FirstStaging"] TO flightState["FirstStaging"].
	burnLogFlush(flightPath, rowList, TRUE).
	SET result["ComputeTime"] TO TIME:SECONDS - runStart.
	SET result["RealComputeTime"] TO ROUND(flightLogElapsed(logContext) - runRealStart, 3).
	// an ascent is only reported if it ends before guidance could take over
	IF ascentOnly {
		IF flight["Snapshots"]:LENGTH = 0 {
			SET result["Reason"] TO lastReason.
			simLogResult(result).
		}
	} ELSE {
		simLogResult(result).
	}
	RETURN result.
}

// ---------------------------------------------------------------- the kick heading
// How many degrees further from north toward east the kick heading of a flight should have been, for the delta V that
// the plane costs to be least. Two things cost it:
// Removing the distance y and speed v from the target plane that the flight left at its handoff. Left alone, gravity
// swings the ship through that plane and back, at the angular rate w of the orbit. Sideways thrust u has to bring both
// to zero by the cutoff, which takes
//		the integral of u sin(w t) / w = y			the integral of u cos(w t) = -v
// It costs the integral of u^2 / (2 a) beside a thrust acceleration a: least early, while the thrust is high, and not
// possible in a coast. The least is c' N c / 2, with c = (y, -v) and N the inverse of the integral of a g g' over the
// phases of thrust, g = (sin(w t) / w, cos(w t)).
// Pointing the speed over the ground away from the direction of the plane, which loses speed along it. With s the part
// of that speed across the plane, and V all of it, that is about s^2 / (2 V). So taking out all of the error from the
// plane during the climb is not the best: the best heading lies between that and the direction of the plane.
// Turning the heading by d radians adds d times the two slopes to y and to both v and s.
LOCAL FUNCTION simHeadingTurn {
	PARAMETER phaseList, timeToGo, planeDistance, planeSpeed, distanceSlope, speedSlope, trackAcross, trackSpeed.
	LOCAL orbitRate IS SQRT(bodyMu / simBurnAim()["Radius"] ^ 3).		// radians per second
	LOCAL sumSine IS 0.
	LOCAL sumMixed IS 0.
	LOCAL sumCosine IS 0.
	LOCAL phaseStart IS 0.
	FOR phase IN phaseList {
		LOCAL phaseEnd IS MIN(timeToGo, phaseStart + phase["Duration"]).
		IF phase["Kind"] <> "Coast" AND phase["Duration"] > 0 AND phaseEnd > phaseStart {
			LOCAL pieceTime IS (phaseEnd - phaseStart) / headingPieces.
			LOCAL pieceWeight IS phase["DeltaV"] / phase["Duration"] * pieceTime.
			LOCAL pieceNumber IS 0.
			UNTIL pieceNumber >= headingPieces {
				LOCAL pieceAngle IS orbitRate * (phaseStart + (pieceNumber + 0.5) * pieceTime) * CONSTANT:RADTODEG.
				// distances are taken in units of the time to go, which keeps the sums near each other in size
				LOCAL sinePart IS SIN(pieceAngle) / (orbitRate * timeToGo).
				LOCAL cosinePart IS COS(pieceAngle).
				SET sumSine TO sumSine + pieceWeight * sinePart * sinePart.
				SET sumMixed TO sumMixed + pieceWeight * sinePart * cosinePart.
				SET sumCosine TO sumCosine + pieceWeight * cosinePart * cosinePart.
				SET pieceNumber TO pieceNumber + 1.
			}
		}
		SET phaseStart TO phaseStart + phase["Duration"].
	}
	// c, and its change with the heading
	LOCAL distancePart IS planeDistance / timeToGo.
	LOCAL speedPart IS -planeSpeed.
	LOCAL distanceChange IS distanceSlope / timeToGo.
	LOCAL speedChange IS -speedSlope.
	LOCAL determinant IS sumSine * sumCosine - sumMixed ^ 2.
	IF determinant <= 0 OR trackSpeed < 1 RETURN 0.
	LOCAL slopeTerm IS (sumCosine * distanceChange * distancePart - sumMixed * (distanceChange * speedPart + speedChange * distancePart) + sumSine * speedChange * speedPart) / determinant + speedSlope * trackAcross / trackSpeed.
	LOCAL curveTerm IS (sumCosine * distanceChange ^ 2 - 2 * sumMixed * distanceChange * speedChange + sumSine * speedChange ^ 2) / determinant + speedSlope ^ 2 / trackSpeed.
	IF curveTerm <= 0 RETURN 0.
	LOCAL turnRadians IS -slopeTerm / curveTerm.
	RETURN MAX(-headingStepLimit, MIN(headingStepLimit, turnRadians * CONSTANT:RADTODEG)).
}

// Takes the heading for the next flights from one that has been flown, if it reached orbit, within the limits or not.
// Returns TRUE if it moved
LOCAL FUNCTION simAdjustHeading {
	PARAMETER result.
	IF NOT (result["Success"] OR result["Excess"] > 0) OR ABS(result["HeadingTurn"]) < headingDeadband RETURN FALSE.
	SET headingGuess TO normalizeAngle360(result["Heading"] + result["HeadingTurn"]).
	RETURN TRUE.
}

// ---------------------------------------------------------------- the search
// A plan is a kick and a takeover, written as its coast: -1 for an early takeover, or for a takeover after separation
// the seconds that the engines after it light later than usual. The ascent of each kick is flown once, and every
// takeover goes on from it.
LOCAL noErrors IS LEXICON("KickError", 0, "Thrust", 1, "Drag", 1).
LOCAL noPath IS LEXICON("Speed", LIST(), "Angle", LIST()).
// why a search without a plan may have failed
LOCAL searchStop IS "".					// why the search was given up, "" if it was not
LOCAL lowestApoapsis IS 1E12.			// m, the lowest at any takeover
// the errors that a plan is flown with before it is chosen if flyErrorCases is set, those that fail most often first.
// Kick errors are left out: the corrections during the climb remove them in the simulation
LOCAL checkCases IS LIST().
IF flyErrorCases {
	checkCases:ADD(LIST("Thrust +2%", LEXICON("KickError", 0, "Thrust", 1.02, "Drag", 1))).
	checkCases:ADD(LIST("Thrust -2%", LEXICON("KickError", 0, "Thrust", 0.98, "Drag", 1))).
	checkCases:ADD(LIST("Drag doubled", LEXICON("KickError", 0, "Thrust", 1, "Drag", 2))).
}
LOCAL coastList IS LIST(-1).		// the coasts that the sweep tries
LOCAL shortestCoast IS 0.			// s

// whether a group from firstGroup on has RCS with propellant that can fire forward
LOCAL FUNCTION simForwardRcs {
	PARAMETER firstGroup.
	LOCAL groupIndex IS firstGroup.
	UNTIL groupIndex >= groups:LENGTH {
		LOCAL stageEntry IS shipInfo["Stage " + groups[groupIndex]["StageIndex"]].
		IF stageEntry["fuelRCSMass"] > 0 {
			FOR onePart IN stageEntry["RCS"] {
				IF onePart:ENABLED AND onePart:FOREENABLED RETURN TRUE.
			}
		}
		SET groupIndex TO groupIndex + 1.
	}
	RETURN FALSE.
}

// Whether the flight could coast before engines that light after a separation. Without stock rockets those engines may
// need their propellant settled first, so a later stage has to have RCS that can fire forward
LOCAL FUNCTION simCoastAllowed {
	IF NOT (coastSetting:TYPENAME = "String" AND coastSetting = "Default") RETURN coastSetting.
	IF isStock() RETURN TRUE.
	RETURN simForwardRcs(1).
}

// Why the insertion cannot be through a transfer orbit, "" if it can. The engines of the last stage that has any are the
// ones that have to be shut down and started again
LOCAL FUNCTION simTransferProblem {
	LOCAL lastGroup IS -1.
	LOCAL groupIndex IS 0.
	UNTIL groupIndex >= groups:LENGTH {
		IF groups[groupIndex]["OwnEngines"] > 0 SET lastGroup TO groupIndex.
		SET groupIndex TO groupIndex + 1.
	}
	IF lastGroup < 0 RETURN "no engines were found".
	FOR cluster IN clusters {
		IF cluster["Group"] = lastGroup AND NOT cluster["Restart"] RETURN "the engines of the last stage cannot be shut down and started again".
	}
	IF NOT isStock() AND NOT simForwardRcs(lastGroup) RETURN "the last stage has no RCS to settle the propellant before the second ignition".
	RETURN "".
}

// Sets the coasts that the search tries after a separation, from the period of a circular orbit at the height that the
// engines are cut at
LOCAL FUNCTION simSetCoasts {
	LOCAL orbitPeriod IS 2 * CONSTANT:PI * SQRT(simBurnAim()["Radius"] ^ 3 / bodyMu).
	SET coastStep TO MAX(coastResolution, ROUND(orbitPeriod * 0.005)).
	coastList:CLEAR().
	coastList:ADD(-1).
	SET shortestCoast TO 0.
	IF coastPossible {
		IF NOT isStock() SET shortestCoast TO settings["UllageTime"].
		LOCAL coastText IS "".
		FOR coastFraction IN coastFractions {
			LOCAL coastSeconds IS MAX(shortestCoast, ROUND(orbitPeriod * coastFraction)).
			IF NOT coastList:CONTAINS(coastSeconds) {
				coastList:ADD(coastSeconds).
				SET coastText TO coastText + " " + coastSeconds.
			}
		}
		flightLogReport(logContext, "Takeovers tried: early, and after separation with coasts of (s)" + coastText).
	}
	RETURN orbitPeriod.
}

// what has been flown at one climb speed
LOCAL FUNCTION simNewCache {
	RETURN LEXICON("Ascents", LEXICON(), "Tried", LEXICON(), "Results", LIST(), "Checked", LIST(), "SideLoaded", FALSE, "Flat", FALSE).
}

// flies a flight on from the copy that its ascent kept for a coast. "Flown" is FALSE if there is none
LOCAL FUNCTION simBranch {
	PARAMETER ascentFlight, coastMode, runLabel.
	LOCAL snapshotName IS "Direct".
	IF coastMode >= 0 SET snapshotName TO "Coast".
	IF NOT ascentFlight["Snapshots"]:HASKEY(snapshotName) RETURN LEXICON("Flown", FALSE, "Success", FALSE, "Excess", 0).
	LOCAL branch IS simCopyFlight(ascentFlight["Snapshots"][snapshotName]).
	RETURN simFly(branch, coastMode, runLabel).
}

// the result of a plan, flying it only if it has not been flown
LOCAL FUNCTION simPlanOf {
	PARAMETER kickAngle, coastMode, climbSpeed, runLabel, cache.
	LOCAL planKey IS ROUND(kickAngle, 3) + " " + coastMode.
	IF cache["Tried"]:HASKEY(planKey) RETURN cache["Tried"][planKey].
	LOCAL kickKey IS "" + ROUND(kickAngle, 3).
	IF NOT cache["Ascents"]:HASKEY(kickKey) {
		LOCAL newFlight IS simNewFlight(kickAngle, climbSpeed, noErrors, noPath).
		LOCAL ascentEnd IS simFly(newFlight, -2, "Ascent")["Reason"].
		// the sweep goes up in kick, so a side load reached before any ascent was too flat is what is holding it back
		IF ascentEnd = "starts descending" SET cache["Flat"] TO TRUE.
		IF ascentEnd = "side load too high" AND NOT cache["Flat"] SET cache["SideLoaded"] TO TRUE.
		cache["Ascents"]:ADD(kickKey, newFlight).
	}
	LOCAL outcome IS simBranch(cache["Ascents"][kickKey], coastMode, runLabel).
	cache["Tried"]:ADD(planKey, outcome).
	IF outcome["Flown"] {
		cache["Results"]:ADD(outcome).
		IF outcome["Apoapsis"]:TYPENAME = "Scalar" SET lowestApoapsis TO MIN(lowestApoapsis, outcome["Apoapsis"]).
	}
	RETURN outcome.
}

// How good a plan is: any within the limits is better than any over them, which is better than one that did not get to
// orbit. Among the first, more mass is better. Among the second, less over the limit.
LOCAL FUNCTION simScore {
	PARAMETER outcome.
	IF outcome["Success"] RETURN 1000000000 + outcome["FinalMass"].
	IF outcome["Excess"] > 0 RETURN -outcome["Excess"].
	RETURN -1000000000.
}

// whether guidance tried to take over in some of the flights, and at no attempt were the engines strong enough for orbit
LOCAL FUNCTION simAllTooWeak {
	PARAMETER cache.
	LOCAL attempted IS FALSE.
	FOR outcome IN cache["Results"] {
		IF outcome["Tries"] > 0 {
			IF outcome["StrongEnough"] RETURN FALSE.
			SET attempted TO TRUE.
		}
	}
	RETURN attempted.
}

// the best result so far, an empty lexicon if there is none that came near an orbit
LOCAL FUNCTION simBest {
	PARAMETER cache.
	LOCAL best IS LEXICON().
	LOCAL bestScore IS -1000000000.
	FOR outcome IN cache["Results"] {
		IF simScore(outcome) > bestScore {
			SET best TO outcome.
			SET bestScore TO simScore(outcome).
		}
	}
	RETURN best.
}

// flies every coast of a kick, and takes the heading for the next kick from the best of them. Returns whether guidance
// could take over from its ascent
LOCAL FUNCTION simTryKick {
	PARAMETER kickAngle, climbSpeed, runLabel, cache.
	LOCAL anyFlown IS FALSE.
	LOCAL bestOfKick IS LEXICON().
	FOR coastMode IN coastList {
		IF NOT abortRequested {
			LOCAL outcome IS simPlanOf(kickAngle, coastMode, climbSpeed, runLabel, cache).
			IF outcome["Flown"] {
				SET anyFlown TO TRUE.
				IF NOT bestOfKick:HASKEY("Success") SET bestOfKick TO outcome.
				ELSE IF simScore(outcome) > simScore(bestOfKick) SET bestOfKick TO outcome.
			}
		}
	}
	// only a flight within the limits is a fair guide
	IF bestOfKick:HASKEY("Success") {
		IF bestOfKick["Success"] simAdjustHeading(bestOfKick).
	}
	RETURN anyFlown.
}

// flies the best plan again with the heading that it should have had, for as long as that makes a better one
LOCAL FUNCTION simPolishHeading {
	PARAMETER climbSpeed, cache.
	LOCAL passNumber IS 0.
	LOCAL working IS TRUE.
	UNTIL NOT working OR passNumber >= headingPolishes OR abortRequested {
		SET passNumber TO passNumber + 1.
		SET working TO FALSE.
		LOCAL best IS simBest(cache).
		IF best:HASKEY("Success") {
			IF simAdjustHeading(best) {
				LOCAL kickKey IS "" + ROUND(best["Kick"], 3).
				// the ascent, and what has been flown from it, belong to the old heading
				IF cache["Ascents"]:HASKEY(kickKey) cache["Ascents"]:REMOVE(kickKey).
				LOCAL planKey IS ROUND(best["Kick"], 3) + " " + best["Coast"].
				IF cache["Tried"]:HASKEY(planKey) cache["Tried"]:REMOVE(planKey).
				LOCAL outcome IS simPlanOf(best["Kick"], best["Coast"], climbSpeed, "Heading", cache).
				SET working TO simScore(outcome) > simScore(best).
			}
		}
	}
}

// Every coast for each of the kicks, from the smallest up, until the kicks have become so flat that their ascents end
// before guidance can take over. If nothing is within the limits, the gap above the largest kick that guidance could
// take over from is searched as well, since the flattest ascents are the ones that overshoot the orbit least.
LOCAL FUNCTION simSweep {
	PARAMETER kickValues, climbSpeed, cache.
	LOCAL highestAscent IS -1.
	LOCAL missAbove IS -1.
	LOCAL misses IS 0.
	LOCAL listIndex IS 0.
	UNTIL listIndex >= kickValues:LENGTH OR misses >= failuresToStop OR abortRequested {
		LOCAL kickAngle IS kickValues[listIndex].
		IF simTryKick(kickAngle, climbSpeed, "Sweep", cache) {
			SET highestAscent TO kickAngle.
			SET missAbove TO -1.
			SET misses TO 0.
		} ELSE IF highestAscent >= 0 {
			IF missAbove < 0 SET missAbove TO kickAngle.
			SET misses TO misses + 1.
		}
		SET listIndex TO listIndex + 1.
	}
	LOCAL best IS simBest(cache).
	IF best:HASKEY("Success") {
		IF best["Success"] RETURN.
	}
	UNTIL missAbove < 0 OR missAbove - highestAscent <= kickResolution OR abortRequested {
		LOCAL middleKick IS (highestAscent + missAbove) / 2.
		IF simTryKick(middleKick, climbSpeed, "Edge", cache) SET highestAscent TO middleKick.
		ELSE SET missAbove TO middleKick.
	}
}
// Steps around the best plan, in kick, in coast and in both at once (the best coast gets longer as the kick gets larger),
// moving to anything better and halving the steps when there is nothing better
LOCAL FUNCTION simRefine {
	PARAMETER climbSpeed, cache, kickFree.
	LOCAL best IS simBest(cache).
	IF NOT best:HASKEY("Success") RETURN.
	SET headingGuess TO best["Heading"].		// neighbors are compared at the same heading
	LOCAL kickStep IS 0.5.
	LOCAL timeStep IS coastStep.
	LOCAL passNumber IS 0.
	LOCAL working IS TRUE.
	UNTIL NOT working OR passNumber >= refinePasses OR abortRequested {
		SET passNumber TO passNumber + 1.
		LOCAL bestKick IS best["Kick"].
		LOCAL bestCoast IS best["Coast"].
		LOCAL moves IS LIST(LIST(1, 0), LIST(-1, 0)).
		IF bestCoast >= 0 {
			FOR move IN LIST(LIST(0, 1), LIST(0, -1), LIST(1, 1), LIST(-1, -1)) moves:ADD(move).
		}
		FOR move IN moves {
			LOCAL nextKick IS bestKick + move[0] * kickStep.
			LOCAL nextCoast IS bestCoast.
			IF bestCoast >= 0 SET nextCoast TO MAX(shortestCoast, ROUND(bestCoast + move[1] * timeStep)).
			IF nextKick > 0 AND (kickFree OR move[0] = 0) AND NOT abortRequested simPlanOf(nextKick, nextCoast, climbSpeed, "Refine", cache).
		}
		LOCAL newBest IS simBest(cache).
		IF simScore(newBest) > simScore(best) SET best TO newBest.
		ELSE IF kickStep > kickResolution OR timeStep > coastResolution {
			SET kickStep TO MAX(kickResolution, kickStep / 2).
			SET timeStep TO MAX(coastResolution, ROUND(timeStep / 2)).
		} ELSE SET working TO FALSE.
	}
}

// flies a plan with the errors, correcting toward its path the way the flight will. Returns how many passed, in the
// order of checkCases. With stopAtFailure, the first one that fails is the last one flown
LOCAL FUNCTION simChecks {
	PARAMETER plan, stopAtFailure.
	LOCAL planPath IS LEXICON("Speed", plan["PathSpeed"], "Angle", plan["PathAngles"]).
	LOCAL passes IS 0.
	LOCAL failed IS FALSE.
	FOR oneCase IN checkCases {
		IF NOT abortRequested AND NOT (failed AND stopAtFailure) {
			// the same heading as the plan
			SET headingGuess TO plan["Heading"].
			flightLogReport(logContext, "Check: " + oneCase[0]).
			LOCAL newFlight IS simNewFlight(plan["Kick"], plan["ClimbSpeed"], oneCase[1], planPath).
			SET newFlight["StopAtDirect"] TO plan["Coast"] < 0.
			simFly(newFlight, -2, "Ascent " + oneCase[0]).
			IF simBranch(newFlight, plan["Coast"], oneCase[0])["Success"] SET passes TO passes + 1.
			ELSE SET failed TO TRUE.
		}
	}
	RETURN passes.
}

// Flies the plans within the limits with errors, the heaviest first, until one passes them all. Plans close to one that
// has been checked are left out, as they would end much the same way. Returns a lexicon of "Plan" and "Passes" (the
// cases passed before the first failure) for the best of those checked now, empty if there was none to check
LOCAL FUNCTION simSelect {
	PARAMETER cache.
	LOCAL checked IS cache["Checked"].
	LOCAL chosen IS LEXICON().
	LOCAL searching IS TRUE.
	UNTIL NOT searching OR checked:LENGTH >= checkTries OR abortRequested {
		LOCAL nextPlan IS LEXICON().
		FOR outcome IN cache["Results"] {
			IF outcome["Success"] {
				LOCAL isNew IS TRUE.
				FOR earlier IN checked {
					IF ABS(earlier["Kick"] - outcome["Kick"]) < 0.5 AND ABS(earlier["Coast"] - outcome["Coast"]) < 1.4 * coastStep SET isNew TO FALSE.
				}
				IF isNew {
					IF NOT nextPlan:HASKEY("Success") SET nextPlan TO outcome.
					ELSE IF outcome["FinalMass"] > nextPlan["FinalMass"] SET nextPlan TO outcome.
				}
			}
		}
		IF nextPlan:HASKEY("Success") {
			checked:ADD(nextPlan).
			IF checkCases:LENGTH > 0 flightLogReport(logContext, "Checking kick " + ROUND(nextPlan["Kick"], 2) + ", " + simCoastText(nextPlan["Coast"]) + " (" + ROUND(nextPlan["FinalMass"] / 1000, 2) + " t)").
			LOCAL passes IS simChecks(nextPlan, TRUE).
			IF NOT chosen:HASKEY("Passes") SET chosen TO LEXICON("Plan", nextPlan, "Passes", passes).
			ELSE IF passes > chosen["Passes"] SET chosen TO LEXICON("Plan", nextPlan, "Passes", passes).
			IF passes = checkCases:LENGTH SET searching TO FALSE.
		} ELSE SET searching TO FALSE.
	}
	RETURN chosen.
}

// adds plans beside those that failed a check: shorter coasts, which are less upset by errors, and kicks to both sides
LOCAL FUNCTION simWiden {
	PARAMETER climbSpeed, cache, kickFree.
	IF cache["Checked"]:LENGTH = 0 RETURN.
	LOCAL first IS cache["Checked"][0].
	SET headingGuess TO first["Heading"].
	LOCAL moves IS LIST(LIST(0.5, 0), LIST(-0.5, 0)).
	IF first["Coast"] >= 0 {
		FOR move IN LIST(LIST(0, -1.5), LIST(0, -3), LIST(0.5, 1.5), LIST(-0.5, -1.5)) moves:ADD(move).
	}
	FOR move IN moves {
		LOCAL nextKick IS first["Kick"] + move[0].
		LOCAL nextCoast IS first["Coast"].
		IF nextCoast >= 0 SET nextCoast TO MAX(shortestCoast, ROUND(nextCoast + move[1] * coastStep)).
		IF nextKick > 0 AND (kickFree OR move[0] = 0) AND NOT abortRequested simPlanOf(nextKick, nextCoast, climbSpeed, "Widen", cache).
	}
}

// keeps the better of two answers of simSelect: more cases passed, then more mass
LOCAL FUNCTION simBetterChoice {
	PARAMETER heldChoice, newerChoice.
	IF NOT newerChoice:HASKEY("Plan") RETURN heldChoice.
	IF NOT heldChoice:HASKEY("Plan") RETURN newerChoice.
	IF newerChoice["Passes"] > heldChoice["Passes"] RETURN newerChoice.
	IF newerChoice["Passes"] = heldChoice["Passes"] AND newerChoice["Plan"]["FinalMass"] > heldChoice["Plan"]["FinalMass"] RETURN newerChoice.
	RETURN heldChoice.
}

// The search for a plan with one kind of insertion, at other climb speeds as long as there is no good plan: higher ones,
// unless kicks were turned down for their side load, which a slower climb kicks in thicker air but at less speed.
// Returns the answer of simSelect that was best, empty if there is no plan
LOCAL FUNCTION simSearch {
	PARAMETER kickValues.
	// a fraction of the speed of a circular orbit at the height that the engines are cut at
	LOCAL climbSpeed IS speedFraction * SQRT(bodyMu / simBurnAim()["Radius"]).
	LOCAL chosen IS LEXICON().
	LOCAL speedList IS LIST().
	LOCAL speedIndex IS 0.
	LOCAL searching IS TRUE.
	UNTIL NOT searching {
		flightLogReport(logContext, "Searching with a climb speed of " + ROUND(climbSpeed, 1) + " m/s").
		LOCAL cache IS simNewCache().
		simSweep(kickValues, climbSpeed, cache).
		// closing in on a plan is only needed when the sweep found none within the limits
		LOCAL best IS simBest(cache).
		IF best:HASKEY("Success") {
			IF NOT best["Success"] simRefine(climbSpeed, cache, singleKick < 0).
		}
		simPolishHeading(climbSpeed, cache).
		flightLogTiming(logContext, "Search at " + ROUND(climbSpeed, 1) + " m/s").
		LOCAL selected IS simSelect(cache).
		SET chosen TO simBetterChoice(chosen, selected).
		IF NOT selected:HASKEY("Plan") flightLogReport(logContext, "No plan within the limits at this speed").
		ELSE IF selected["Passes"] < checkCases:LENGTH {
			// look beside the plans that failed before giving up on this speed
			simWiden(climbSpeed, cache, singleKick < 0).
			SET chosen TO simBetterChoice(chosen, simSelect(cache)).
		}
		IF selected:HASKEY("Plan") flightLogTiming(logContext, "Checks at " + ROUND(climbSpeed, 1) + " m/s").
		// another climb speed would not give the ship stronger engines
		IF NOT chosen:HASKEY("Plan") AND simAllTooWeak(cache) {
			SET searchStop TO "The upper stage is too weak. At best it needs " + ROUND(leastShortfall["Burn"]) +
				" s of burning to reach orbital speed, and the ship falls back after " + ROUND(leastShortfall["Aloft"]) +
				" s. Give it more thrust".
			RETURN chosen.
		}
		// without a plan that passes everything, try a higher speed
		LOCAL goodEnough IS FALSE.
		IF chosen:HASKEY("Plan") SET goodEnough TO chosen["Passes"] = checkCases:LENGTH.
		// side load turning kicks down at the first speed means that a slower one may well do better, even with a plan
		IF cache["SideLoaded"] AND speedIndex = 0 SET goodEnough TO FALSE.
		IF speedList:LENGTH = 0 {
			LOCAL speedMultiple IS speedRaiseFactor.
			IF cache["SideLoaded"] SET speedMultiple TO 1 / speedLowerFactor.
			LOCAL nextSpeed IS climbSpeed.
			UNTIL speedList:LENGTH >= speedTries {
				SET nextSpeed TO nextSpeed * speedMultiple.
				speedList:ADD(nextSpeed).
			}
		}
		IF speedIndex < speedList:LENGTH AND NOT goodEnough AND NOT abortRequested {
			SET climbSpeed TO speedList[speedIndex].
			SET speedIndex TO speedIndex + 1.
		} ELSE SET searching TO FALSE.
	}
	RETURN chosen.
}

// The state on the pad, all read in the same physics tick, and the target orbit over it as it is now. Sets the pad
// globals and orbitGoal. Returns a lexicon of "Latitude", "SurfaceMotion", "Azimuth" and "AzimuthSine"
LOCAL FUNCTION simReadPad {
	WAIT 0.
	SET padPosition TO SHIP:POSITION - SHIP:BODY:POSITION.
	SET padVelocity TO SHIP:VELOCITY:ORBIT.
	LOCAL surfaceMotion IS SHIP:VELOCITY:ORBIT - SHIP:VELOCITY:SURFACE.
	LOCAL spinUnit IS SHIP:BODY:ANGULARVEL:NORMALIZED.
	SET northDir TO VXCL(padPosition, SHIP:NORTH:VECTOR):NORMALIZED.
	IF VDOT(VCRS(spinUnit, padPosition), surfaceMotion) < 0 SET spinUnit TO -spinUnit.
	SET airSpinAxis TO spinUnit * (2 * CONSTANT:PI / SHIP:BODY:ROTATIONPERIOD).
	SET eastDir TO VCRS(airSpinAxis, padPosition):NORMALIZED.
	SET padAltitude TO padPosition:MAG - bodyRadius.
	LOCAL latitudeNow IS SHIP:LATITUDE.

	LOCAL goalSpeed IS SQRT(bodyMu / (bodyRadius + orbitAltitude)).
	LOCAL azimuthSine IS COS(ABS(inclinationValue)) / COS(latitudeNow).
	LOCAL azimuth IS ARCSIN(MAX(-1, MIN(1, azimuthSine))).
	IF inclinationValue < 0 SET azimuth TO 180 - azimuth.
	SET inertialDir TO (northDir * COS(azimuth) + eastDir * SIN(azimuth)):NORMALIZED.
	SET orbitGoal TO LEXICON("Radius", bodyRadius + orbitAltitude, "Speed", goalSpeed,
		"Normal", VCRS(padPosition, inertialDir):NORMALIZED).
	RETURN LEXICON("Latitude", latitudeNow, "SurfaceMotion", surfaceMotion, "Azimuth", azimuth, "AzimuthSine", azimuthSine).
}

// ---------------------------------------------------------------- the flight
// The flight follows the plan with the same rules as the simulation, from what the ship measures. It is flown from the
// controls of the loop terminal (globalSteer and globalThrottle).
LOCAL flownPath IS logBase + " flown.csv".
LOCAL flownGuidancePath IS logBase + " flownGuidance.csv".




// time since liftoff, s
LOCAL FUNCTION flightClock {
	PARAMETER fly.
	RETURN TIME:SECONDS - fly["Liftoff"].
}

LOCAL FUNCTION flightEvent {
	PARAMETER fly, eventText.
	flightLogReport(logContext, "T+" + ROUND(flightClock(fly), 1) + " " + eventText).
}




// the number of launch clamps that still hold the ship, and whether the next staging releases any
LOCAL FUNCTION flightClamps {
	LOCAL clampCount IS 0.
	LOCAL releasesNext IS FALSE.
	FOR onePart IN SHIP:PARTS {
		IF onePart:HASMODULE("LaunchClamp") {
			SET clampCount TO clampCount + 1.
			IF onePart:STAGE = STAGE:NUMBER - 1 SET releasesNext TO TRUE.
		}
	}
	RETURN LEXICON("Count", clampCount, "Next", releasesNext).
}

// An engine that is dropped by the time the ship leaves the pad, as when a decoupler is in the same staging as the
// launch clamps, would be left behind. Returns what is wrong with the staging order, "" if nothing is
LOCAL FUNCTION flightStagingProblem {
	FOR oneEngine IN liftoffList {
		IF oneEngine:DECOUPLEDIN >= liftoffStage RETURN "the ship leaves the pad at stage " + liftoffStage + ", but an engine lit for the liftoff is dropped by then. Move that decoupler to a later staging than the launch clamps".
	}
	RETURN "".
}

// Stages until the engines of the liftoff are lit and no clamp holds the ship. Nothing further is staged before the
// engines that are already lit have come up to their thrust. Returns FALSE if the launch could not be made
LOCAL FUNCTION flightLiftoff {
	PARAMETER launchEngines.
	// engines that are staged already but not running, as on a lander that has shut them down, are started: no staging would
	FOR oneEngine IN launchEngines {
		IF oneEngine:STAGE >= STAGE:NUMBER AND NOT oneEngine:IGNITION oneEngine:ACTIVATE().
	}
	LOCAL presses IS 0.
	UNTIL presses >= 12 OR abortKeyPressed() {
		LOCAL clamps IS flightClamps().
		LOCAL allLit IS TRUE.
		LOCAL anyLit IS FALSE.
		FOR oneEngine IN launchEngines {
			IF oneEngine:IGNITION SET anyLit TO TRUE.
			ELSE SET allLit TO FALSE.
		}
		IF allLit AND clamps["Count"] = 0 RETURN TRUE.
		IF anyLit {
			LOCAL waitStart IS TIME:SECONDS.
			LOCAL upToThrust IS FALSE.
			UNTIL upToThrust OR abortKeyPressed() {
				SET upToThrust TO TRUE.
				FOR oneEngine IN launchEngines {
					IF oneEngine:IGNITION AND NOT oneEngine:THROTTLELOCK {
						IF oneEngine:THRUST < 0.95 * oneEngine:AVAILABLETHRUST SET upToThrust TO FALSE.
					}
				}
				IF NOT upToThrust AND TIME:SECONDS - waitStart > 15 {
					flightLogReport(logContext, "The engines did not come up to thrust").
					RETURN FALSE.
				}
				WAIT 0.
			}
		}
		IF abortKeyPressed() RETURN FALSE.
		WAIT UNTIL STAGE:READY.
		STAGE.
		SET presses TO presses + 1.
		// no wait after the staging that completes the liftoff, so that the climb is controlled from the start
		LOCAL done IS flightClamps()["Count"] = 0.
		FOR oneEngine IN launchEngines {
			IF NOT oneEngine:IGNITION SET done TO FALSE.
		}
		IF done RETURN TRUE.
		WAIT 0.5.
	}
	IF NOT abortRequested flightLogReport(logContext, "The ship did not lift off after " + presses + " stagings").
	RETURN FALSE.
}

// Staging, by the rules that the simulation follows. stageIfNeeded (library.ks) says when something has to be staged. A
// staging that drops parts is made at once. One that only lights engines waits as long as stageFunction would, and after
// the separation that the plan coasts at, that much longer. Without stock rockets, RCS settles the propellant first.
// The propellant left in the tanks of each stage, for the "resources" reason of stageIfNeeded (empty drop tanks that feed a
// core that still burns). shipInfo holds what was there when it was built, at the pad and after each drop; without this,
// drop tanks were only dropped when the core ran dry (ScanSat, 2026-12-08). It reads only the propellant, which is all that
// the staging needs, rather than all that updateShipInfoResources works out.
LOCAL FUNCTION flightRefreshPropellant {
	IF shipInfo["PartCount"] <> SHIP:PARTS:LENGTH RETURN.		// stageIfNeeded builds shipInfo again, with the propellant
	FOR stageNumber IN RANGE(0, shipInfo["NumberOfStages"]) {
		LOCAL stageInfo IS shipInfo["Stage " + stageNumber].
		IF stageInfo["PropellantCapacity"] > 0 {
			LOCAL propellantMass IS 0.
			FOR eachPart IN stageInfo["FuelParts"] {
				FOR eachResource IN eachPart:RESOURCES {
					IF shipInfo["Propellants"]:HASKEY(eachResource:NAME) SET propellantMass TO propellantMass + eachResource:AMOUNT * resourceDensity(eachResource:NAME).
				}
			}
			SET stageInfo["PropellantMass"] TO propellantMass.
		}
	}
}

LOCAL FUNCTION flightStaging {
	PARAMETER fly, plan.
	IF fly["UllageOff"] >= 0 AND TIME:SECONDS >= fly["UllageOff"] {
		SET SHIP:CONTROL:FORE TO 0.
		SET SHIP:CONTROL:NEUTRALIZE TO TRUE.
		RCS OFF.
		SET fly["UllageOff"] TO -1.
	}
	// an engine that has just been lit may take a moment to push, which must not look like a reason to stage again
	IF NOT STAGE:READY OR TIME:SECONDS < fly["LitAt"] + settings["IgnitionGrace"] RETURN.
	IF TIME:SECONDS >= fly["PropellantAt"] {
		flightRefreshPropellant().
		SET fly["PropellantAt"] TO TIME:SECONDS + 0.5.
	}
	IF stageIfNeeded(TRUE, FALSE) = "None" {
		SET fly["DryAt"] TO -1.
		SET fly["DropPending"] TO FALSE.
		SET fly["Dropped"] TO FALSE.
		SET fly["IgniteAt"] TO -1.
		RETURN.
	}
	IF fly["DryAt"] < 0 {
		SET fly["DryAt"] TO TIME:SECONDS.
		SET fly["DryQ"] TO SHIP:Q * CONSTANT:ATMTOKPA * 1000.
		SET fly["DryLow"] TO ALTITUDE < atmosphereHeight.
	}
	IF nextStageDropsParts() {
		// guidance waits for the drop (see the flight loop), so that a slow pass does not delay it
		SET fly["DropPending"] TO TRUE.
		IF TIME:SECONDS >= fly["DryAt"] + settings["Reaction"] {
			LOCAL separationRecord IS stagingRecord().
			STAGE.
			// launchUPFG stages at once, as the plan does, and never turns prograde for the side load as stageFunction would
			logStagingRecord(separationRecord, "Not applied", 0).
			SET fly["DropPending"] TO FALSE.
			SET fly["Dropped"] TO TRUE.
			SET fly["DroppedAt"] TO TIME:SECONDS.
			flightEvent(fly, "Separation, stage " + STAGE:NUMBER).
		}
		RETURN.
	}
	// a staging that only lights engines while others burn is made at once
	IF flightEngines()["Lit"] > 0 {
		STAGE.
		flightEvent(fly, "Staging, stage " + STAGE:NUMBER).
		RETURN.
	}
	IF fly["IgniteAt"] < 0 {
		LOCAL stageCommands IS 1.
		IF fly["Dropped"] SET stageCommands TO 2.
		LOCAL commandTime IS settings["Command"].
		IF stagingNeedsLongWait(fly["DryLow"]) SET commandTime TO settings["Command"] + stagingLongWait - stagingShortWait.
		LOCAL extraCoast IS 0.
		// The coast belongs to the staging that it followed in the plan. It is made there even if the air is thicker than
		// in the plan, since guidance only takes over after it
		IF plan["Coast"] >= 0 AND NOT fly["Separated"] AND STAGE:NUMBER - 1 <= plan["CoastStage"] {
			SET fly["Separated"] TO TRUE.
			SET extraCoast TO plan["Coast"].
			IF fly["DryQ"] >= coastMaxQ flightEvent(fly, "WARNING: separating in thicker air than planned, " + ROUND(fly["DryQ"] / 1000, 1) + " kPa").
		}
		SET fly["IgniteAt"] TO fly["DryAt"] + stagingGap(stageCommands, settings["Reaction"], commandTime) + extraCoast.
		IF NOT isStock() AND fly["Dropped"] SET fly["IgniteAt"] TO MAX(fly["IgniteAt"], fly["DroppedAt"] + settings["UllageTime"]).
		flightEvent(fly, "Next engines light in " + ROUND(fly["IgniteAt"] - TIME:SECONDS, 1) + " s").
		// RCS helps the ship turn while nothing pushes
		IF extraCoast > 0 AND settings["RcsInCoast"] { RCS ON. }
	}
	IF NOT isStock() AND TIME:SECONDS >= fly["IgniteAt"] - settings["UllageTime"] {
		RCS ON.
		SET SHIP:CONTROL:FORE TO 1.
	}
	IF TIME:SECONDS >= fly["IgniteAt"] {
		STAGE.
		flightEvent(fly, "Ignition, stage " + STAGE:NUMBER).
		SET fly["IgniteAt"] TO -1.
		SET fly["DryAt"] TO -1.
		SET fly["Dropped"] TO FALSE.
		SET fly["LitAt"] TO TIME:SECONDS.
		SET fly["UllageOff"] TO TIME:SECONDS + 1.
	}
}

// The model of the ship as it is now, for guidance: the same lexicons that the simulation builds on the pad, and a flight
// state at this moment. Engines that a coming staging will light are marked to light then.
LOCAL FUNCTION flightModel {
	PARAMETER fly.
	updateShipInfo().
	simBuildVehicle(flightLitEngines(), FALSE).
	LOCAL model IS flightLiveModel(vehicle, liftoffStage, fly["IgniteAt"], fly["Liftoff"]).
	SET fly["Model"] TO model.
	SET fly["ModelMass"] TO SHIP:MASS * 1000.
	SET fly["ModelParts"] TO SHIP:PARTS:LENGTH.
	SET fly["ModelStage"] TO STAGE:NUMBER.
	SET fly["ModelLit"] TO flightEngines()["Lit"].
	RETURN model.
}

// Guidance takes over: the model is built, and UPFG is iterated until it settles. Returns TRUE if it did
LOCAL FUNCTION flightTakeover {
	PARAMETER fly, goalFixed.
	SET fly["Tries"] TO fly["Tries"] + 1.
	LOCAL realBefore IS flightLogElapsed(logContext).
	LOCAL model IS flightModel(fly).
	LOCAL phaseList IS vehiclePhases(vehicle, model, settings["MaxG"] * g_0, settings["LimitStep"]).
	LOCAL converged IS simConverge(phaseList, model["Position"], model["Velocity"], goalFixed, "Flight", fly["Tries"]).
	LOCAL failure IS converged["Error"].
	LOCAL solution IS converged["Solution"].
	LOCAL spare IS 0.
	IF failure = "" {
		// with a transfer orbit, what is left over has to cover the circularization burn too
		SET spare TO solution["Margin"] - simCircDeltaV().
		IF spare < 0 SET failure TO "not enough delta V".
	}
	IF failure <> "" {
		flightEvent(fly, "Guidance did not take over: " + failure).
		RETURN FALSE.
	}
	IF transferMode {
		// the engines that will be burning at the cutoff, with the ignitions that they have left now
		LOCAL phaseEnd IS 0.
		LOCAL phaseIndex IS 0.
		LOCAL atCutoff IS FALSE.
		UNTIL atCutoff OR phaseIndex >= phaseList:LENGTH {
			SET phaseEnd TO phaseEnd + phaseList[phaseIndex]["Duration"].
			IF phaseEnd >= solution["Tgo"] {
				SET atCutoff TO TRUE.
				IF NOT phaseList[phaseIndex]["Restart"] flightEvent(fly, "WARNING: the engines that will be cut cannot be started again. The circularization burn may not be possible").
			}
			SET phaseIndex TO phaseIndex + 1.
		}
	}
	SET fly["Guided"] TO TRUE.
	SET fly["NextCycle"] TO TIME:SECONDS.
	SET fly["Solution"] TO solution.
	SET fly["SolutionTime"] TO fly["Liftoff"] + model["Clock"].
	SET fly["LastTime"] TO fly["SolutionTime"].
	SET fly["LastPosition"] TO model["Position"].
	SET fly["LastVelocity"] TO model["Velocity"].
	flightEvent(fly, "Guidance takes over: " + ROUND(solution["Tgo"]) + " s to go, " + ROUND(spare) +
		" m/s to spare (" + ROUND(flightLogElapsed(logContext) - realBefore, 1) + " s to work out)").
	RETURN TRUE.
}

// One guidance cycle: what the engines have done since the last one is taken from the velocity to go, the model is
// brought up to date, and UPFG is run on from there
LOCAL FUNCTION flightGuide {
	PARAMETER fly, goalFixed, throttleShare.
	LOCAL realBefore IS flightLogElapsed(logContext).
	LOCAL rebuild IS fly["ModelStage"] <> STAGE:NUMBER OR fly["ModelParts"] <> SHIP:PARTS:LENGTH.
	IF NOT rebuild SET rebuild TO fly["ModelLit"] <> flightEngines()["Lit"].
	IF rebuild flightModel(fly).
	LOCAL model IS fly["Model"].
	// the position, velocity and propellant used since the model was last brought up to date (libraryFlightLive.ks)
	LOCAL reading IS flightLiveUpdate(vehicle, model, fly["ModelMass"], fly["Liftoff"], throttleShare).
	LOCAL shipPosition IS reading["Position"].
	LOCAL shipVelocity IS reading["Velocity"].
	LOCAL now IS reading["Now"].
	SET fly["ModelMass"] TO reading["Mass"].

	LOCAL solution IS fly["Solution"].
	LOCAL gravityMean IS (burnGravity(fly["LastPosition"], bodyMu) + burnGravity(shipPosition, bodyMu)) * 0.5.
	SET solution["Vgo"] TO solution["Vgo"] - (shipVelocity - fly["LastVelocity"] - gravityMean * (now - fly["LastTime"])).
	SET fly["LastTime"] TO now.
	SET fly["LastPosition"] TO shipPosition.
	SET fly["LastVelocity"] TO shipVelocity.
	LOCAL phaseList IS vehiclePhases(vehicle, model, settings["MaxG"] * g_0, settings["LimitStep"]).
	LOCAL newSolution IS simUpfg(phaseList, shipPosition, shipVelocity, solution, goalFixed).
	LOCAL failure IS newSolution["Error"].
	IF failure = "" {
		SET fly["Solution"] TO newSolution.
		SET fly["SolutionTime"] TO now.
		SET solution TO newSolution.
	} ELSE SET fly["Errors"] TO fly["Errors"] + 1.
	IF connectionToKSC() {
		LOCAL upDir IS shipPosition:NORMALIZED.
		LOCAL forwardDir IS VCRS(goalFixed["Normal"], upDir):NORMALIZED.
		LOCAL aimNow IS simAim(solution, now - fly["SolutionTime"]).
		LOG flightLogRow(LIST(ROUND(now - fly["Liftoff"], 2), solution["Tgo"], solution["Vgo"]:MAG, solution["Margin"],
			90 - VANG(upDir, aimNow), ARCTAN2(VDOT(aimNow, goalFixed["Normal"]), VDOT(aimNow, forwardDir)),
			VANG(SHIP:FACING:VECTOR, flightToRaw(aimNow)), shipPosition:MAG - bodyRadius, VDOT(shipVelocity, upDir),
			VDOT(shipVelocity, forwardDir), phaseList:LENGTH, rebuild, failure, ROUND(flightLogElapsed(logContext) - realBefore, 3))) TO flownGuidancePath.
	}
}

// Sets the physics warp level (0 is normal time) once, when the level that the script wants changes. fly["Warp"] is that
// wanted level, not the game's: a level changed by hand in between is left as it is
LOCAL FUNCTION flightSetWarp {
	PARAMETER fly, level.
	IF level = fly["Warp"] RETURN.
	IF level > 0 SET KUNIVERSE:TIMEWARP:MODE TO "PHYSICS".
	SET KUNIVERSE:TIMEWARP:WARP TO level.
	SET fly["Warp"] TO level.
	flightEvent(fly, "Physics warp " + (level + 1) + "x").
}

// Whether time is to be warped now: from shortly after the liftoff until shortly before the cutoff
LOCAL FUNCTION flightMayWarp {
	PARAMETER fly.
	IF flightClock(fly) < settings["WarpStartDelay"] RETURN FALSE.
	IF NOT fly["Guided"] RETURN TRUE.
	RETURN fly["Solution"]["Tgo"] - (TIME:SECONDS - fly["SolutionTime"]) > settings["WarpCutoffLead"].
}

// ---------------------------------------------------------------- the flight screen
// From liftoff to the cutoff the terminal shows one screen of the state of the flight, written again every DisplayInterval
// seconds. Everything that is reported meanwhile (flightEvent) goes to the list of events at the bottom of it, and is
// printed in full when the flight ends (screenEnd).








// Writes the screen. screenData has the state of the flight loop: "Clock" (s since liftoff), "Air" (velocity through the air),
// "Load" (dynamic pressure, Pa), "Aim" (the direction that the ship is told to point in), "Trailing" (the direction that the
// top of the ship trails in near the vertical), "Engines" (flightEngines) and "Offset" (degrees off the prograde)
LOCAL FUNCTION flightScreen {
	PARAMETER fly, plan, goalFixed, screenData.
	LOCAL screenWidth IS TERMINAL:WIDTH - 1.
	LOCAL screenRows IS TERMINAL:HEIGHT - 1.
	LOCAL guided IS fly["Guided"].
	LOCAL clockNow IS screenData["Clock"].
	LOCAL airLoad IS screenData["Load"].
	LOCAL engineData IS screenData["Engines"].
	LOCAL upDir IS SHIP:UP:VECTOR.
	LOCAL foreNow IS SHIP:FACING:FOREVECTOR.
	LOCAL aimRaw IS screenData["Aim"].
	LOCAL massNow IS SHIP:MASS * 1000.
	LOCAL distanceNow IS (-SHIP:BODY:POSITION):MAG.
	flightAxes().
	LOCAL shipPosition IS flightToFixed(-SHIP:BODY:POSITION).
	LOCAL shipVelocity IS flightToFixed(SHIP:VELOCITY:ORBIT).

	// the mode, and what the ship is doing in it
	LOCAL modeText IS fly["Phase"].
	IF modeText = "Vertical" SET modeText TO "Vertical climb".
	ELSE IF modeText = "Hold" SET modeText TO "Hold after the kick".
	ELSE IF modeText = "Prograde" SET modeText TO "Prograde, on the planned path".
	ELSE IF modeText = "Guided" SET modeText TO "Guidance (UPFG)".
	LOCAL stateText IS "Engines burning".
	IF engineData["Lit"] = 0 {
		IF fly["IgniteAt"] >= 0 SET stateText TO "Coasting, engines light in " + screenNumber(fly["IgniteAt"] - TIME:SECONDS, 1, 0) + " s".
		ELSE SET stateText TO "No engine is burning".
	} ELSE IF fly["DryAt"] >= 0 SET stateText TO "Staging".

	// speeds: relative to the ground until guidance takes over, then to the orbit
	LOCAL speedTitle IS "SPEED RELATIVE TO THE GROUND".
	LOCAL velocityNow IS screenData["Air"].
	IF guided {
		SET speedTitle TO "SPEED RELATIVE TO THE ORBIT".
		SET velocityNow TO SHIP:VELOCITY:ORBIT.
	}
	LOCAL climbRate IS VDOT(velocityNow, upDir).
	LOCAL levelRate IS VXCL(upDir, velocityNow):MAG.
	LOCAL totalRate IS velocityNow:MAG.

	// attitude: pitch above the horizon, yaw out of the target plane, roll about the way that the ship points
	LOCAL aimFromUp IS VANG(upDir, aimRaw).
	LOCAL foreFromUp IS VANG(upDir, foreNow).
	LOCAL pitchNow IS 90 - foreFromUp.
	LOCAL pitchWanted IS 90 - aimFromUp.
	LOCAL yawKnown IS aimFromUp > 2 AND aimFromUp < 178 AND foreFromUp > 2 AND foreFromUp < 178.
	LOCAL yawNow IS 0.
	LOCAL yawWanted IS 0.
	LOCAL headingNow IS 0.
	LOCAL headingWanted IS 0.
	IF yawKnown {
		LOCAL forwardFixed IS VCRS(goalFixed["Normal"], flightToFixed(upDir)):NORMALIZED.
		LOCAL foreFixed IS flightToFixed(foreNow).
		LOCAL aimFixed IS flightToFixed(aimRaw).
		SET yawNow TO ARCTAN2(VDOT(foreFixed, goalFixed["Normal"]), VDOT(foreFixed, forwardFixed)).
		SET yawWanted TO ARCTAN2(VDOT(aimFixed, goalFixed["Normal"]), VDOT(aimFixed, forwardFixed)).
		LOCAL northDir IS SHIP:NORTH:VECTOR.
		LOCAL eastDir IS VCRS(upDir, northDir).
		SET headingNow TO normalizeAngle360(ARCTAN2(VDOT(foreNow, eastDir), VDOT(foreNow, northDir))).
		SET headingWanted TO normalizeAngle360(ARCTAN2(VDOT(aimRaw, eastDir), VDOT(aimRaw, northDir))).
	}
	LOCAL rollNow IS screenRoll(foreNow, SHIP:FACING:TOPVECTOR, upDir, screenData["Trailing"]).
	LOCAL attackAngle IS 0.
	IF screenData["Air"]:MAG > 1 SET attackAngle TO VANG(foreNow, screenData["Air"]).

	// the engines
	LOCAL thrustNow IS engineData["Total"].
	LOCAL gravityHere IS bodyMu / (distanceNow * distanceNow).
	LOCAL feltNow IS MAX(0, thrustNow - airLoad * dragArea) / massNow / g_0.
	LOCAL ispText IS "-":PADLEFT(8).
	IF engineData["Flow"] > 0 SET ispText TO screenNumber(thrustNow / (engineData["Flow"] * g_0), 1, 8).

	// the orbit now, and the one that the flight is to reach
	LOCAL eccentricityNow IS SHIP:ORBIT:ECCENTRICITY.
	LOCAL periodText IS "-":PADLEFT(10).
	IF eccentricityNow < 1 SET periodText TO screenClock(SHIP:ORBIT:PERIOD):PADLEFT(10).
	LOCAL goalApoapsis IS orbitAltitude.
	LOCAL goalPeriapsis IS goalFixed["Radius"] - bodyRadius.
	LOCAL goalAxis IS bodyRadius + (goalApoapsis + goalPeriapsis) / 2.
	LOCAL goalEccentricity IS (goalApoapsis - goalPeriapsis) / (2 * bodyRadius + goalApoapsis + goalPeriapsis).
	LOCAL goalPeriod IS 2 * CONSTANT:PI * SQRT(goalAxis * goalAxis * goalAxis / bodyMu).

	LOCAL screenList IS LIST().
	screenList:ADD(screenPair("launchUPFG " + SHIP:NAME:SUBSTRING(0, MIN(SHIP:NAME:LENGTH, 26)),
		"T+" + screenNumber(clockNow, 1, 7) + " s  Stage " + STAGE:NUMBER + "  Warp " + ROUND(KUNIVERSE:TIMEWARP:RATE, 1) + "x")).
	screenList:ADD(screenPair("Mode: " + modeText, stateText)).
	screenList:ADD("":PADRIGHT(screenWidth):REPLACE(" ", "-")).

	LOCAL yawLine IS screenAngles("Yaw", 0, 0, 0, FALSE).
	LOCAL headingLine IS screenAngles("Heading", 0, 0, 0, FALSE).
	IF yawKnown {
		SET yawLine TO screenAngles("Yaw", yawNow, yawWanted, yawNow - yawWanted, TRUE).
		SET headingLine TO screenAngles("Heading", headingNow, headingWanted, normalizeAngle180(headingNow - headingWanted), TRUE).
	}
	// the angle of attack means something only in air
	LOCAL attackText IS "-":PADLEFT(8).
	IF airLoad > 50 SET attackText TO screenNumber(attackAngle, 1, 8).

	screenList:ADD(screenPair(speedTitle, "ATTITUDE (deg) " + "now":PADLEFT(8) + "wanted":PADLEFT(8) + "error":PADLEFT(8))).
	screenList:ADD(screenPair(screenLine("Climb rate", screenNumber(climbRate, 1, 9) + " m/s"), screenAngles("Pitch", pitchNow, pitchWanted, pitchNow - pitchWanted, TRUE))).
	screenList:ADD(screenPair(screenLine("Level speed", screenNumber(levelRate, 1, 9) + " m/s"), yawLine)).
	screenList:ADD(screenPair(screenLine("Total speed", screenNumber(totalRate, 1, 9) + " m/s"), screenAngles("Roll", rollNow, 0, rollNow, TRUE))).
	screenList:ADD(screenPair(screenLine("Altitude", screenNumber((distanceNow - bodyRadius) / 1000, 2, 9) + " km"), headingLine)).
	IF guided screenList:ADD(screenPair(screenLine("Goal level speed", screenNumber(goalFixed["Speed"], 1, 9) + " m/s"), (" Attack angle"):PADRIGHT(15) + attackText)).
	ELSE screenList:ADD(screenPair(screenLine("Offset from path", screenNumber(screenData["Offset"], 2, 9) + " deg"), (" Attack angle"):PADRIGHT(15) + attackText)).
	screenList:ADD("").

	// the engines, and the guidance or the plan
	LOCAL rightLines IS LIST().
	IF guided {
		LOCAL solution IS fly["Solution"].
		LOCAL timeToGo IS solution["Tgo"] - (TIME:SECONDS - fly["SolutionTime"]).
		rightLines:ADD("GUIDANCE").
		rightLines:ADD(screenLine("Time to go", screenNumber(timeToGo, 0, 8) + " s  (" + screenClock(timeToGo) + ")")).
		rightLines:ADD(screenLine("Velocity to go", screenNumber(solution["Vgo"]:MAG, 1, 8) + " m/s")).
		rightLines:ADD(screenLine("Delta V to spare", screenNumber(solution["Margin"], 0, 8) + " m/s")).
		rightLines:ADD(screenLine("Cutoff at", "T+" + screenNumber(clockNow + timeToGo, 0, 6) + " s")).
		rightLines:ADD(screenLine("Guidance errors", screenNumber(fly["Errors"], 0, 8))).
		rightLines:ADD(screenLine("Solution age", screenNumber(TIME:SECONDS - fly["SolutionTime"], 1, 8) + " s")).
	} ELSE {
		LOCAL takeoverText IS "early".
		IF plan["Coast"] >= 0 SET takeoverText TO "after separation".
		rightLines:ADD("PLAN").
		rightLines:ADD(screenLine("Kick", screenNumber(plan["Kick"], 1, 0) + " deg at " + screenNumber(plan["Heading"], 1, 0))).
		rightLines:ADD(screenLine("Takeover", takeoverText)).
		IF hasAtmosphere rightLines:ADD(screenLine("Takeover needs Q <", screenNumber(handoffQ / 1000, 1, 8) + " kPa")).
		ELSE rightLines:ADD(screenLine("First try", "after the climb")).
		rightLines:ADD(screenLine("Max Q so far", screenNumber(fly["MaxQ"] / 1000, 1, 8) + " kPa")).
		rightLines:ADD(screenLine("Planned cutoff", "T+" + screenNumber(plan["CutoffTime"], 0, 6) + " s")).
		rightLines:ADD(screenLine("Planned mass", screenNumber(plan["FinalMass"] / 1000, 2, 8) + " t at cutoff")).
	}
	screenList:ADD(screenPair("ENGINES", rightLines[0])).
	screenList:ADD(screenPair(screenLine("Thrust", screenNumber(thrustNow / 1000, 1, 9) + " kN"), rightLines[1])).
	screenList:ADD(screenPair(screenLine("Throttle", screenNumber(globalThrottle * 100, 0, 9) + " %"), rightLines[2])).
	screenList:ADD(screenPair(screenLine("Fuel flow", screenNumber(engineData["Flow"], 2, 9) + " kg/s"), rightLines[3])).
	screenList:ADD(screenPair(screenLine("Specific impulse", ispText + " s"), rightLines[4])).
	screenList:ADD(screenPair(screenLine("Mass", screenNumber(massNow / 1000, 2, 9) + " t"), rightLines[5])).
	screenList:ADD(screenPair(screenLine("Thrust to weight", screenNumber(thrustNow / (massNow * gravityHere), 2, 9)), rightLines[6])).
	screenList:ADD(screenLine("Felt acceleration", screenNumber(feltNow, 2, 7) + " g, limit " + flightGLimitText(settings["MaxG"]))).
	screenList:ADD(screenLine("Dynamic pressure", screenNumber(airLoad / 1000, 2, 7) + " kPa")).
	screenList:ADD("").

	// the orbit
	screenList:ADD(screenPair("ORBIT                    now    target", "                         now    target")).
	screenList:ADD(screenPair(screenLine("Apoapsis, km", screenNumber(APOAPSIS / 1000, 2, 10) + screenNumber(goalApoapsis / 1000, 2, 10)),
		screenLine("Semi-major axis", screenNumber(SHIP:ORBIT:SEMIMAJORAXIS / 1000, 2, 10) + screenNumber(goalAxis / 1000, 2, 10)))).
	screenList:ADD(screenPair(screenLine("Periapsis, km", screenNumber(PERIAPSIS / 1000, 2, 10) + screenNumber(goalPeriapsis / 1000, 2, 10)),
		screenLine("Inclination", screenNumber(SHIP:ORBIT:INCLINATION, 3, 10) + screenNumber(ABS(inclinationValue), 3, 10)))).
	screenList:ADD(screenPair(screenLine("Eccentricity", screenNumber(eccentricityNow, 4, 10) + screenNumber(goalEccentricity, 4, 10)),
		screenLine("Period", periodText + screenClock(goalPeriod):PADLEFT(10)))).
	screenList:ADD(screenPair(screenLine("To apoapsis", screenClock(ETA:APOAPSIS):PADLEFT(10)),
		screenLine("Out of plane", screenNumber(VDOT(shipPosition, goalFixed["Normal"]), 0, 7) + " m " + screenNumber(VDOT(shipVelocity, goalFixed["Normal"]), 2, 7) + " m/s"))).
	screenList:ADD("").

	// the events, as many as there is room for
	screenList:ADD("EVENTS").
	IF screenWidth >= 40 {
		LOCAL eventLines IS screenEventLines(logContext["Events"], MAX(0, screenRows - screenList:LENGTH), screenWidth).
		FOR eventLine IN eventLines screenList:ADD(eventLine).
	}

	LOCAL rowIndex IS 0.
	UNTIL rowIndex >= screenRows {
		LOCAL rowText IS "".
		IF rowIndex < screenList:LENGTH SET rowText TO screenList[rowIndex].
		IF rowText:LENGTH > screenWidth SET rowText TO rowText:SUBSTRING(0, screenWidth).
		PRINT rowText:PADRIGHT(screenWidth) AT (0, rowIndex).
		SET rowIndex TO rowIndex + 1.
	}
}

// Ends the flight screen: the terminal is cleared and every event of the flight is printed, so that what follows is
// printed below them
LOCAL FUNCTION screenEnd {
	IF NOT logContext["ScreenActive"] RETURN.
	SET logContext["ScreenActive"] TO FALSE.
	CLEARSCREEN.
	PRINT "launchUPFG flight".
	FOR eventText IN logContext["Events"] PRINT eventText.
}

// ends all automatic control of the ship
LOCAL FUNCTION flightAbort {
	PARAMETER abortText.
	screenEnd().
	SET SHIP:CONTROL:NEUTRALIZE TO TRUE.
	endScript().		// loop.ks: releases steering, throttle and time warp
	SET abortRequested TO TRUE.		// endScript clears it, and a script that ran this one has to be able to see it
	SET dontKillAfterScript TO FALSE.
	flightLogReport(logContext, abortText).
	SET loopMessage TO "launchUPFG: " + abortText.
}

// Gives the operator confirmTime seconds to stop the launch. Returns TRUE to launch: when that time is up, or as soon as
// Enter is pressed. Returns FALSE if the abort key (End) is pressed
LOCAL FUNCTION flightConfirm {
	PARAMETER passes.
	IF SHIP:STATUS <> "PRELAUNCH" AND SHIP:STATUS <> "LANDED" {
		PRINT "Not on the launchpad or landed, so the plan is not flown".
		RETURN FALSE.
	}
	// This takes every key typed so far. An Enter typed during the simulation must not start the launch at once, but an
	// End typed since the plan was found still stops it
	IF abortKeyPressed() RETURN FALSE.
	PRINT " ".
	IF passes < checkCases:LENGTH PRINT "WARNING: this plan did not pass every error case".
	LOCAL deadline IS resultsShown + confirmTime.
	LOCAL timeLeft IS MAX(0, ROUND(deadline - TIME:SECONDS)).
	IF useWindow PRINT "ACCEPTING this plan in " + timeLeft + " s, then waiting for the launch window".
	ELSE PRINT "LAUNCHING with this plan in " + timeLeft + " s".
	PRINT "Press End to quit, or Enter to launch now".
	// the time left is shown again at each ten seconds
	LOCAL nextNotice IS FLOOR((timeLeft - 1) / 10) * 10.
	UNTIL TIME:SECONDS >= deadline {
		IF TERMINAL:INPUT:HASCHAR {
			LOCAL typed IS TERMINAL:INPUT:GETCHAR().
			IF typed = abortKey {
				SET abortRequested TO TRUE.
				RETURN FALSE.
			}
			IF typed = TERMINAL:INPUT:ENTER RETURN TRUE.
		}
		IF nextNotice > 0 AND deadline - TIME:SECONDS <= nextNotice {
			PRINT "Launching in " + nextNotice + " s".
			SET nextNotice TO nextNotice - 10.
		}
		WAIT 0.1.
	}
	RETURN TRUE.
}

// The second burn of an insertion through a transfer orbit: a node at the apoapsis that makes the orbit circular, flown
// by Exec.ks, which turns the ship, warps to the node, settles the propellant if it has to and burns
LOCAL FUNCTION flightCircularize {
	PARAMETER fly.
	IF HASNODE {
		flightLogReport(logContext, "There is a maneuver node already, so none was made for the circularization. Run circ and exec").
		RETURN.
	}
	LOCAL apoapsisTime IS TIME:SECONDS + ETA:APOAPSIS.
	LOCAL apoapsisPosition IS POSITIONAT(SHIP, apoapsisTime) - SHIP:BODY:POSITION.
	// a transfer to the radius that the ship is at then is a circular orbit (libraryTransfer.ks)
	LOCAL circBurn IS hohmannBurn(apoapsisPosition, VELOCITYAT(SHIP, apoapsisTime):ORBIT, apoapsisPosition:MAG, SHIP:BODY).
	LOCAL circNode IS NODE(apoapsisTime, circBurn["radial"], 0, circBurn["prograde"]).
	ADD circNode.
	flightEvent(fly, "Circularization node: " + ROUND(circBurn["prograde"], 1) + " m/s in " + timeToString(apoapsisTime - TIME:SECONDS)).
	activateOmniAntennae().
	IF findScriptPath("Exec") = "" {
		flightLogReport(logContext, "Exec is not on this ship or the archive, so the circularization burn is not flown. Run exec").
		RETURN.
	}
	runShipOrArchive("Exec", settings["UllageTime"], settings["RcsInCoast"]).
	// the node is left if the burn was not made
	IF NOT abortRequested AND HASNODE {
		IF NEXTNODE:DELTAV:MAG < 5 REMOVE NEXTNODE.
	}
}

// Runs a step of WaitForLaunchWindow.ks for the target plane. Returns FALSE if it was aborted
LOCAL FUNCTION flightWindow {
	PARAMETER windowStep, leadDegrees.
	SET abortLaunch TO FALSE.
	IF NOT runShipOrArchive("waitForLaunchWindow", ABS(inclinationValue), lanValue, FALSE, windowStep, leadDegrees) RETURN FALSE.
	RETURN NOT (abortLaunch OR abortRequested).
}

// Warps to the window that was chosen before the simulation, early enough for the ship to settle.
// The plan holds at any time of day, since it goes the same way from the same site. Returns FALSE if aborted
LOCAL FUNCTION flightWaitForWindow {
	LOCAL leadDegrees IS windowSettle * 360 / SHIP:BODY:ROTATIONPERIOD.
	IF NOT flightWindow(CHOOSE "North" IF inclinationValue > 0 ELSE "South", leadDegrees) RETURN FALSE.
	PRINT "At the launch window. Settling for " + windowSettle + " s".
	LOCAL settleStart IS TIME:SECONDS.
	WAIT UNTIL TIME:SECONDS >= settleStart + windowSettle OR abortKeyPressed().
	RETURN NOT abortRequested.
}

// flies the plan from the launchpad into orbit
LOCAL FUNCTION flightRun {
	PARAMETER plan.
	CLEARSCREEN.
	PRINT "launchUPFG flight. Press End to abort".
	SET transferMode TO plan["Transfer"].
	LOCAL kickHeading IS plan["Heading"].
	LOCAL plannedPath IS LEXICON("Speed", plan["PathSpeed"], "Angle", plan["PathAngles"]).

	updateShipInfo().
	simFindLiftoff().
	LOCAL launchEngines IS liftoffList:COPY().
	LOCAL stagingProblem IS flightStagingProblem().
	IF stagingProblem <> "" {
		flightLogReport(logContext, "NOT LAUNCHED: " + stagingProblem).
		SET loopMessage TO "launchUPFG: " + stagingProblem.
		RETURN.
	}

	IF connectionToKSC() {
		LOG "Time (s),Phase,Stage Number,Altitude (m),Surface Speed (m/s),Vertical Speed (m/s),Horizontal Speed (m/s)," +
			"Pitch Command (deg),Prograde Pitch (deg),Planned Pitch (deg),Offset (deg),Facing Error (deg),Roll Error (deg)," +
			"Angle Of Attack (deg),Q (kPa),Mass (kg)," +
			"Thrust (kN),Throttle,Felt Acceleration (g),g Limit,Plane Distance (m),Plane Speed (m/s),Apoapsis (m)," +
			"Longest Pass (s),Warp Level,Real Elapsed (s)" TO flownPath.
		LOG "Time (s),Time To Go (s),Velocity To Go (m/s),Delta V Margin (m/s),Command Pitch (deg),Command Yaw (deg)," +
			"Facing Error (deg),Altitude (m),Vertical Speed (m/s),Horizontal Speed (m/s),Phases,Model Rebuilt,Error," +
			"Real Compute Time (s)" TO flownGuidancePath.
	}

	SET KUNIVERSE:TIMEWARP:WARP TO 0.
	SAS OFF.
	RCS OFF.
	LADDERS OFF.
	IF SHIP:BODY:ATM:EXISTS {
		PANELS OFF.
		RADIATORS OFF.
	}
	SET globalThrottle TO 0.
	// a ship that stands on its own, rather than in launch clamps, must not try to turn until it is off the ground
	LOCAL fromGround IS SHIP:STATUS = "LANDED".
	LOCAL standAttitude IS SHIP:FACING.
	SET globalSteer TO HEADING(kickHeading, 90).
	IF fromGround SET globalSteer TO standAttitude.
	setLockedThrottle(TRUE).
	setLockedSteering(TRUE).

	// no countdown: the launch starts as soon as the plan is accepted, or once the ship has settled at its window
	IF abortKeyPressed() {
		flightAbort("Launch aborted before liftoff").
		RETURN.
	}
	SET globalThrottle TO 1.
	IF NOT flightLiftoff(launchEngines) {
		flightAbort("Launch aborted at liftoff").
		RETURN.
	}
	// The target plane is the one over the pad now, as the ship leaves it. The pad has moved with the turning of the body
	// since the simulation
	simReadPad().
	flightAxes().
	LOCAL burnAim IS simBurnAim().
	LOCAL goalFixed IS LEXICON("Radius", burnAim["Radius"], "Speed", burnAim["Speed"], "Normal", flightToFixed(burnAim["Normal"])).

	LOCAL fly IS LEXICON("Liftoff", TIME:SECONDS, "Phase", "Vertical", "KickStart", 0, "KickEnd", 0, "MaxQ", 0,
		"DryAt", -1, "DryQ", 0, "DryLow", FALSE, "DropPending", FALSE, "Dropped", FALSE, "DroppedAt", 0, "IgniteAt", -1, "UllageOff", -1,
		"Separated", FALSE, "NextTry", -1, "Tries", 0, "Guided", FALSE, "Solution", 0, "SolutionTime", 0, "LastTime", 0,
		"LastPosition", V(0, 0, 0), "LastVelocity", V(0, 0, 0), "Errors", 0, "Model", 0, "ModelMass", 0, "ModelParts", 0,
		"ModelStage", 0, "ModelLit", 0, "NextCycle", 0, "LitAt", -1000, "Warp", 0, "Antennae", FALSE, "PropellantAt", 0).
	CLEARSCREEN.
	SET logContext["ScreenActive"] TO TRUE.
	flightEvent(fly, "Liftoff, heading " + ROUND(kickHeading, 2)).
	LOCAL lastPass IS TIME:SECONDS.
	LOCAL longestPass IS 0.
	LOCAL nextStaging IS 0.
	LOCAL nextLog IS 0.
	LOCAL nextScreen IS 0.
	LOCAL lastMomentum IS 0.
	LOCAL lastMomentumTime IS -1.
	LOCAL throttleShare IS 1.
	LOCAL idleSince IS -1.
	LOCAL outcome IS "".

	UNTIL outcome <> "" {
		IF abortKeyPressed() {
			flightAbort("Launch aborted at T+" + ROUND(flightClock(fly))).
			RETURN.
		}
		LOCAL now IS flightClock(fly).
		LOCAL passTime IS TIME:SECONDS - lastPass.
		SET lastPass TO TIME:SECONDS.
		SET longestPass TO MAX(longestPass, passTime).

		IF TIME:SECONDS >= nextStaging {
			flightStaging(fly, plan).
			SET nextStaging TO TIME:SECONDS + 0.05.
			// a staging that changes the part count makes stageIfNeeded look over the whole ship again, which can take seconds
			SET now TO flightClock(fly).
		}

		LOCAL upDir IS SHIP:UP:VECTOR.
		LOCAL airVelocity IS SHIP:VELOCITY:SURFACE.
		LOCAL relativeSpeed IS airVelocity:MAG.
		LOCAL heightNow IS (-SHIP:BODY:POSITION):MAG - bodyRadius.
		LOCAL airLoad IS SHIP:Q * CONSTANT:ATMTOKPA * 1000.
		SET fly["MaxQ"] TO MAX(fly["MaxQ"], airLoad).
		// Without an atmosphere there is nothing to wait for. In one, a low load is not enough, since there is next to none
		// on the pad: the load must have been above antennaQ and come down again, or the ship be high up
		IF NOT fly["Antennae"] AND (NOT hasAtmosphere OR (airLoad < antennaQ AND
			((fly["MaxQ"] > antennaQ AND airLoad < 0.8 * fly["MaxQ"]) OR heightNow > atmosphereHeight / 2))) {
			SET fly["Antennae"] TO TRUE.
			activateOmniAntennae().
			flightEvent(fly, "Omni antennae extended").
		}
		LOCAL kickHorizontal IS HEADING(kickHeading, 0):VECTOR.
		LOCAL progradeElevation IS 90.
		IF relativeSpeed > 1 SET progradeElevation TO ARCTAN2(VDOT(airVelocity, upDir), VDOT(airVelocity, kickHorizontal)).

		// changes of phase
		IF fly["Phase"] = "Vertical" AND relativeSpeed >= plan["ClimbSpeed"] AND heightNow - padAltitude >= clearanceHeight {
			SET fly["Phase"] TO "Kick".
			SET fly["KickStart"] TO now.
			flightEvent(fly, "Kick").
			IF fromGround GEAR OFF.
		}
		LOCAL noseElevation IS 90.
		IF fly["Phase"] = "Kick" {
			SET noseElevation TO MAX(90 - kickRate * (now - fly["KickStart"]), 90 - plan["Kick"]).
			IF noseElevation <= 90 - plan["Kick"] + 0.000001 {
				SET fly["Phase"] TO "Hold".
				SET fly["KickEnd"] TO now.
			}
		}
		IF fly["Phase"] = "Hold" {
			SET noseElevation TO 90 - plan["Kick"].
			IF (progradeElevation <= noseElevation AND relativeSpeed > 1) OR now - fly["KickEnd"] >= holdTimeout {
				SET fly["Phase"] TO "Prograde".
				flightEvent(fly, "Prograde").
			}
		}

		LOCAL engineData IS flightEngines().
		LOCAL offsetAngle IS 0.
		LOCAL plannedAngle IS "".
		LOCAL aimRaw IS upDir.

		// Guidance takes over when it did in the plan: as soon as the air is thin enough, after the separation if the plan
		// takes over after it, or as many steps later as the plan took attempts before the one that was within the limits
		IF (fly["Phase"] = "Prograde" OR (NOT hasAtmosphere AND fly["Phase"] <> "Vertical")) AND NOT fly["Guided"] {
			LOCAL lowPressure IS NOT hasAtmosphere.
			IF hasAtmosphere SET lowPressure TO airLoad < handoffQ AND airLoad < 0.8 * fly["MaxQ"].
			LOCAL possible IS lowPressure AND (plan["Coast"] < 0 OR fly["Separated"]).
			IF possible AND fly["NextTry"] < 0 SET fly["NextTry"] TO now + (plan["Tries"] - 1) * coastStep.
			IF possible AND now >= fly["NextTry"] {
				SET fly["NextTry"] TO now + coastStep.
				IF flightTakeover(fly, goalFixed) {
					SET fly["Phase"] TO "Guided".
					SET lastMomentumTime TO -1.
				}
				// working out the takeover takes seconds, so the state of the ship is read again for the rest of the pass and its log row
				SET now TO flightClock(fly).
				SET engineData TO flightEngines().
				SET upDir TO SHIP:UP:VECTOR.
				SET airVelocity TO SHIP:VELOCITY:SURFACE.
				SET relativeSpeed TO airVelocity:MAG.
				SET heightNow TO (-SHIP:BODY:POSITION):MAG - bodyRadius.
				SET airLoad TO SHIP:Q * CONSTANT:ATMTOKPA * 1000.
				SET kickHorizontal TO HEADING(kickHeading, 0):VECTOR.
				IF relativeSpeed > 1 SET progradeElevation TO ARCTAN2(VDOT(airVelocity, upDir), VDOT(airVelocity, kickHorizontal)).
			}
		}

		IF fly["Phase"] = "Guided" {
			LOCAL solution IS fly["Solution"].
			LOCAL sinceSolution IS TIME:SECONDS - fly["SolutionTime"].
			// guidance holds its last solution through the end of the burn. It also skips its cycle while a drop waits for its
			// reaction time (at most a second), since an engine that has just run dry would make it rebuild the model, and that
			// pass is slow enough to hold up the staging. It rebuilds once, after the drop
			LOCAL dropWaiting IS fly["DropPending"] AND TIME:SECONDS < fly["DryAt"] + settings["Reaction"] + 1.
			IF TIME:SECONDS >= fly["NextCycle"] AND solution["Tgo"] - sinceSolution >= 8 AND NOT dropWaiting {
				SET fly["NextCycle"] TO TIME:SECONDS + settings["GuideCycle"].
				flightGuide(fly, goalFixed, throttleShare).
				SET solution TO fly["Solution"].
				SET sinceSolution TO TIME:SECONDS - fly["SolutionTime"].
				SET engineData TO flightEngines().
			}
			// before the engines push, the ship turns to the way that it is to point when they do
			LOCAL aimTime IS sinceSolution.
			IF engineData["Lit"] = 0 AND fly["IgniteAt"] >= 0 SET aimTime TO MAX(aimTime, fly["IgniteAt"] - fly["SolutionTime"]).
			flightAxes().
			SET aimRaw TO flightToRaw(simAim(solution, aimTime)).
			SET noseElevation TO 90 - VANG(upDir, aimRaw).
			SET globalSteer TO flightAttitude(aimRaw, upDir, -kickHorizontal).

			// the engines are cut when the angular momentum reaches its target
			LOCAL shipPosition IS flightToFixed(-SHIP:BODY:POSITION).
			LOCAL shipVelocity IS flightToFixed(SHIP:VELOCITY:ORBIT).
			LOCAL momentum IS shipPosition:MAG * VDOT(shipVelocity, VCRS(goalFixed["Normal"], shipPosition:NORMALIZED):NORMALIZED).
			LOCAL momentumRate IS 0.
			IF lastMomentumTime >= 0 AND TIME:SECONDS > lastMomentumTime SET momentumRate TO (momentum - lastMomentum) / (TIME:SECONDS - lastMomentumTime).
			SET lastMomentum TO momentum.
			SET lastMomentumTime TO TIME:SECONDS.
			IF engineData["Total"] > 0 AND momentum + MAX(0, momentumRate) * (MIN(passTime, 0.1) + settings["CutoffAdvance"]) >= goalFixed["Radius"] * goalFixed["Speed"] {
				SET globalThrottle TO 0.
				SET outcome TO "orbit".
			}
		} ELSE IF fly["Phase"] = "Prograde" {
			// The nose stays over the kick heading, at the elevation of surface prograde in that plane. Following prograde itself
			// would keep whatever the ship drifted sideways in the climb: after a small kick the speed along the heading is only a
			// few m/s, so a drift of 3 m/s turned the path 30 degrees off the heading (Jool Prime, 2026-12-07). Over the kick
			// heading, the drift's share of the speed only shrinks.
			LOCAL sideAngle IS 0.
			IF relativeSpeed > 1 SET sideAngle TO ABS(ARCSIN(MAX(-1, MIN(1, VDOT(airVelocity, VCRS(upDir, kickHorizontal):NORMALIZED) / relativeSpeed)))).
			// corrections toward the planned path, while there is thrust and nothing is being staged
			IF plannedPath["Speed"]:LENGTH > 1 AND engineData["Total"] > 0 AND fly["DryAt"] < 0 {
				SET plannedAngle TO simInterpolate(plannedPath["Speed"], plannedPath["Angle"], relativeSpeed).
				LOCAL offsetCap IS maxOffset.
				IF airLoad > sideLoadLimit SET offsetCap TO MIN(maxOffset, ARCSIN(sideLoadLimit / airLoad)).
				// the angle to the side takes up part of what is allowed off prograde
				SET offsetCap TO SQRT(MAX(0, offsetCap * offsetCap - sideAngle * sideAngle)).
				SET offsetAngle TO MAX(-offsetCap, MIN(offsetCap, correctionGain * (plannedAngle - progradeElevation))).
			}
			SET noseElevation TO progradeElevation + offsetAngle.
			SET aimRaw TO upDir * SIN(noseElevation) + kickHorizontal * COS(noseElevation).
			SET globalSteer TO flightAttitude(aimRaw, upDir, -kickHorizontal).
		} ELSE IF fromGround AND fly["Phase"] = "Vertical" AND heightNow - padAltitude < standHeight {
			SET aimRaw TO standAttitude:VECTOR.
			SET globalSteer TO standAttitude.
		} ELSE {
			SET aimRaw TO HEADING(kickHeading, noseElevation):VECTOR.
			SET globalSteer TO HEADING(kickHeading, noseElevation).
		}

		IF outcome = "" {
			LOCAL dragForce IS airLoad * dragArea.
			SET globalThrottle TO flightThrottle(engineData, dragForce, settings["MaxG"]).
			SET throttleShare TO engineData["MinThrottle"] + globalThrottle * (1 - engineData["MinThrottle"]).
		}

		// physics warp, if it is allowed
		IF physicsWarpPerm > 0 {
			LOCAL warpLevel IS 0.
			IF outcome = "" {
				IF flightMayWarp(fly) SET warpLevel TO physicsWarpPerm.
			}
			flightSetWarp(fly, warpLevel).
		}

		// nothing burning, and nothing left to light
		IF engineData["Total"] <= 0 AND fly["IgniteAt"] < 0 AND fly["DryAt"] < 0 AND now > 5 {
			IF idleSince < 0 SET idleSince TO now.
			IF now - idleSince > 10 SET outcome TO "out of propellant".
		} ELSE SET idleSince TO -1.
		IF NOT fly["Guided"] AND now > 30 AND VERTICALSPEED < -50 SET outcome TO "falling without guidance".

		IF TIME:SECONDS >= nextLog OR outcome <> "" {
			SET nextLog TO TIME:SECONDS + settings["FlownLogInterval"].
			flightAxes().
			LOCAL shipPosition IS flightToFixed(-SHIP:BODY:POSITION).
			LOCAL shipVelocity IS flightToFixed(SHIP:VELOCITY:ORBIT).
			LOCAL massNow IS SHIP:MASS * 1000.
			IF connectionToKSC() LOG flightLogRow(LIST(ROUND(now, 2), fly["Phase"], STAGE:NUMBER, ROUND(heightNow, 1), ROUND(relativeSpeed, 2),
				ROUND(VERTICALSPEED, 2), ROUND(VXCL(upDir, SHIP:VELOCITY:ORBIT):MAG, 2), ROUND(noseElevation, 3),
				ROUND(progradeElevation, 3), plannedAngle, ROUND(offsetAngle, 3), ROUND(VANG(SHIP:FACING:VECTOR, aimRaw), 2),
				// how far the ship is rolled from the roll asked for, and how far it points from its path through the air
				ROUND(VANG(VXCL(SHIP:FACING:VECTOR, SHIP:FACING:TOPVECTOR), VXCL(SHIP:FACING:VECTOR, globalSteer:TOPVECTOR)), 2),
				CHOOSE ROUND(VANG(SHIP:FACING:VECTOR, airVelocity), 2) IF relativeSpeed > 1 ELSE 0,
				ROUND(airLoad / 1000, 4), ROUND(massNow, 1), ROUND(engineData["Total"] / 1000, 2), ROUND(globalThrottle, 4),
				ROUND(MAX(0, engineData["Total"] - airLoad * dragArea) / massNow / g_0, 3), ROUND(settings["MaxG"], 3),
				ROUND(VDOT(shipPosition, goalFixed["Normal"]), 1), ROUND(VDOT(shipVelocity, goalFixed["Normal"]), 2),
				ROUND(APOAPSIS), ROUND(longestPass, 3), KUNIVERSE:TIMEWARP:WARP, flightLogElapsed(logContext))) TO flownPath.
			SET longestPass TO 0.
		}

		// The screen is written again at every interval, apart from the last seconds of the burn: it takes a few ticks, and
		// the cutoff must not be late
		IF TIME:SECONDS >= nextScreen {
			LOCAL screenPause IS FALSE.
			IF fly["Guided"] SET screenPause TO fly["Solution"]["Tgo"] - (TIME:SECONDS - fly["SolutionTime"]) < settings["ScreenQuietTime"].
			IF NOT screenPause AND outcome = "" {
				SET nextScreen TO TIME:SECONDS + settings["DisplayInterval"].
				flightScreen(fly, plan, goalFixed, LEXICON("Clock", now, "Air", airVelocity, "Load", airLoad, "Aim", aimRaw,
					"Trailing", -kickHorizontal, "Engines", engineData, "Offset", offsetAngle)).
			}
		}
		WAIT 0.
	}

	SET globalThrottle TO 0.
	flightSetWarp(fly, 0).
	// the burn is over, so normal time comes back even if a level was set by hand after the script's last change
	IF KUNIVERSE:TIMEWARP:WARP <> 0 SET KUNIVERSE:TIMEWARP:WARP TO 0.
	IF outcome = "orbit" flightEvent(fly, "Engine cutoff").
	WAIT 2.
	screenEnd().
	SET SHIP:CONTROL:NEUTRALIZE TO TRUE.
	RCS OFF.
	flightAxes().
	LOCAL shipPosition IS flightToFixed(-SHIP:BODY:POSITION).
	LOCAL shipVelocity IS flightToFixed(SHIP:VELOCITY:ORBIT).
	flightLogReport(logContext, "---- Flight: " + outcome + " ----").
	LOCAL aimText IS "target " + distanceToString(orbitAltitude, 1).
	LOCAL plannedMass IS plan["FinalMass"].
	IF transferMode {
		SET aimText TO "transfer orbit from " + distanceToString(goalFixed["Radius"] - bodyRadius, 1) + " to " + distanceToString(orbitAltitude, 1).
		SET plannedMass TO plan["CutoffMass"].
	}
	flightLogReport(logContext, "Apoapsis " + distanceToString(APOAPSIS, 2) + ", periapsis " + distanceToString(PERIAPSIS, 2) + " (" + aimText + ")").
	flightLogReport(logContext, "Distance from the target plane " + ROUND(VDOT(shipPosition, goalFixed["Normal"])) + " m, speed out of it " +
		ROUND(VDOT(shipVelocity, goalFixed["Normal"]), 2) + " m/s").
	IF useWindow flightLogReport(logContext, "LAN " + ROUND(SHIP:ORBIT:LAN, 3) + " (target " + ROUND(lanValue, 3) + ")").
	flightLogReport(logContext, "Mass " + ROUND(SHIP:MASS, 2) + " t (plan " + ROUND(plannedMass / 1000, 2) + " t), guidance errors " + fly["Errors"]).
	IF connectionToKSC() activateOmniAntennae().
	IF transferMode AND outcome = "orbit" {
		flightCircularize(fly).
		IF abortRequested SET outcome TO "stopped before the orbit was circular".
		ELSE IF PERIAPSIS < orbitAltitude - MAX(2000, 0.02 * orbitAltitude) SET outcome TO "in the transfer orbit, not circularized".
		flightLogReport(logContext, "---- After the circularization: " + outcome + " ----").
		flightLogReport(logContext, "Apoapsis " + distanceToString(APOAPSIS, 2) + ", periapsis " + distanceToString(PERIAPSIS, 2) +
			" (target " + distanceToString(orbitAltitude, 1) + "), mass " + ROUND(SHIP:MASS, 2) + " t (plan " + ROUND(plan["FinalMass"] / 1000, 2) + " t)").
	}
	IF outcome = "orbit" SET loopMessage TO "launchUPFG: orbit achieved, " + screenNumber(APOAPSIS / 1000, 2, 0) + " by " + screenNumber(PERIAPSIS / 1000, 2, 0) + " km".
	ELSE SET loopMessage TO "launchUPFG: " + outcome + ", apoapsis " + ROUND(APOAPSIS / 1000, 1) + " km, periapsis " + ROUND(PERIAPSIS / 1000, 1) + " km".
}

// ---------------------------------------------------------------- the main program
// reports how the run ended, and leaves it for the loop terminal to show
LOCAL FUNCTION simStop {
	PARAMETER stopText.
	flightLogTiming(logContext, "Stopped early").
	flightLogReport(logContext, stopText).
	SET loopMessage TO "launchUPFG: " + stopText.
}

LOCAL flightPlan IS LEXICON().		// "Plan" and "Passes" of the plan to fly, empty without one
LOCAL FUNCTION simMain {
	IF inputError <> "" {
		PRINT inputError.
		SET loopMessage TO "launchUPFG: " + inputError.
		RETURN.
	}
	IF NOT connectionToKSC() PRINT "No connection to the archive: nothing will be logged".
	flightLogWrite("Step,Real Elapsed (s),Real Duration (s),Game Elapsed (s),Game Duration (s)", timingPath).
	flightLogWrite("Started at real time (UNIX s) " + logContext["RealStart"], summaryPath).
	flightLogTiming(logContext, "Script start").

	// The operator chooses the window before the simulation, since the way that it launches decides what has to be
	// simulated. It is waited for afterward
	IF useWindow {
		IF NOT flightWindow("Choose", 0) {
			PRINT "Aborted".
			SET loopMessage TO "launchUPFG: no launch window chosen".
			RETURN.
		}
		IF NOT launchWindowNorth SET inclinationValue TO -inclinationValue.
		CLEARSCREEN.
		PRINT "launchUPFG prelaunch simulation. Press End to abort".
	}

	LOCAL padRead IS simReadPad().
	LOCAL surfaceMotion IS padRead["SurfaceMotion"].
	LOCAL latitudeNow IS padRead["Latitude"].
	LOCAL goalSpeed IS orbitGoal["Speed"].
	LOCAL azimuthSine IS padRead["AzimuthSine"].
	LOCAL azimuth IS padRead["Azimuth"].
	SET headingGuess TO normalizeAngle360(azimuth).		// until a flight has reached orbit

	// the starting state of the ship, and a copy of it with the logs
	updateShipInfo().
	IF connectionToKSC() {
		logShipInfo(TRUE, shipInfoPath).		// prints a table of the stages, which is cleared below
		CLEARSCREEN.
		PRINT "launchUPFG prelaunch simulation. Press End to abort".
	}
	flightLogTiming(logContext, "shipInfo").

	flightLogReport(logContext, "Ship " + SHIP:NAME + ", orbit " + distanceToString(orbitAltitude, 1) + ", inclination " + inclinationValue).
	IF useWindow flightLogReport(logContext, "LAN " + ROUND(lanValue, 3) + ", launching " + (CHOOSE "north" IF launchWindowNorth ELSE "south") + " at its window").
	// a launch pad is never exactly on the equator, so a small shortfall is not worth a note
	IF ABS(azimuthSine) > 1 AND ABS(latitudeNow) - ABS(inclinationValue) > 0.5 flightLogReport(logContext, "NOTE: the inclination is below the latitude. Launching due east or west").
	IF NOT hasAtmosphere flightLogReport(logContext, "NOTE: no atmosphere. The plan takes no account of the terrain around the ship").
	IF SHIP:STATUS <> "PRELAUNCH" AND SHIP:STATUS <> "LANDED" flightLogReport(logContext, "NOTE: ship status is " + SHIP:STATUS + ", not PRELAUNCH or LANDED").

	flightLogWrite("Kind,Values", setupPath).
	flightLogWrite("Atmosphere columns,Altitude (m),Pressure (atm),Temperature (K),Density (kg/m^3)", setupPath).
	simBuildAtmosphere().
	flightLogTiming(logContext, "Atmosphere").
	flightLogWrite("Engine columns,Group,Config,Ignition Stage,Decoupled In,Vacuum Thrust (N),Low Altitude Thrust (N),Vacuum ISP (s),Low Altitude ISP (s),Flow (kg/s),Thrust Limit (%),Throttleable,Min Throttle,Ignitions,Lights at Liftoff", setupPath).
	simFindLiftoff().
	simBuildVehicle(liftoffList, TRUE).
	flightLogTiming(logContext, "Vehicle").
	IF clusters:LENGTH = 0 OR liftoffStage < 0 {
		simStop("No engines that can push the ship were found").
		RETURN.
	}
	LOCAL highestLit IS liftoffStage.
	FOR oneEngine IN liftoffList SET highestLit TO MAX(highestLit, oneEngine:STAGE).
	flightLogReport(logContext, "Liftoff: the ship leaves the pad at stage " + liftoffStage + " with " + liftoffList:LENGTH + " engines" +
		(CHOOSE ", lit from stage " + highestLit + " on" IF highestLit > liftoffStage ELSE "")).
	LOCAL stagingProblem IS flightStagingProblem().
	IF stagingProblem <> "" {
		simStop("Cannot be launched: " + stagingProblem).
		RETURN.
	}
	SET dragArea TO dragAreaFor(settings["DragArea"], liftoffMass).

	flightLogWrite("Group columns,Order,shipInfo Stage,Drop Stage,Dry Mass (kg),Usable Fuel (kg),Own Engines,Clamp Mass (kg)," +
		"shipInfo fuelMass (kg),shipInfo PropellantMass (kg),shipInfo CurrentMass (kg),shipInfo DeltaV (m/s)", setupPath).
	LOCAL groupIndex IS 0.
	UNTIL groupIndex >= groups:LENGTH {
		LOCAL oneGroup IS groups[groupIndex].
		LOCAL stageEntry IS shipInfo["Stage " + oneGroup["StageIndex"]].
		flightLogWrite(flightLogRow(LIST("Group", groupIndex, oneGroup["StageIndex"], oneGroup["DropStage"], oneGroup["DryMass"],
			oneGroup["Fuel"], oneGroup["OwnEngines"], oneGroup["ClampMass"], stageEntry["fuelMass"],
			stageEntry["PropellantMass"], stageEntry["CurrentMass"], stageEntry["DeltaV"])), setupPath).
		// stageFunction would light it, but the engine would not start
		IF stageEntry["MinIgnitions"] = 0 AND oneGroup["OwnEngines"] > 0 flightLogReport(logContext, "WARNING: shipInfo stage " + oneGroup["StageIndex"] + " has an engine with no ignitions left").
		SET groupIndex TO groupIndex + 1.
	}
	flightLogWrite("Cluster columns,Group,Ignition Stage,Throttleable,Min Throttle,Engines,Flow (kg/s),Thrust at Each Pressure Point (N),,,,,Tank Groups,Lights at Liftoff,Can Start Again", setupPath).
	FOR cluster IN clusters {
		LOCAL tankText IS "".
		FOR tankIndex IN cluster["Tanks"] SET tankText TO tankText + tankIndex + " ".
		flightLogWrite(flightLogRow(LIST("Cluster", cluster["Group"], cluster["Ignition"], cluster["Throttleable"], cluster["MinThrottle"],
			cluster["Count"], cluster["Flow"], cluster["Thrust"][0], cluster["Thrust"][1], cluster["Thrust"][2],
			cluster["Thrust"][3], cluster["Thrust"][4], tankText, cluster["Liftoff"], cluster["Restart"])), setupPath).
	}
	flightLogWrite(flightLogRow(LIST("Pressure points", pressurePoints[0], pressurePoints[1], pressurePoints[2], pressurePoints[3], pressurePoints[4])), setupPath).

	LOCAL padState IS simPadState().
	vehicleStaging(vehicle, padState).
	LOCAL liftoffEngines IS vehicleEngines(vehicle, padState, atmosphereValue(airModel, "Pressure", padAltitude), TRUE).
	LOCAL liftoffThrust IS liftoffEngines["VariableThrust"] + liftoffEngines["FixedThrust"].
	LOCAL liftoffRatio IS liftoffThrust / (vehicleMass(vehicle, padState) * bodyMu / padPosition:SQRMAGNITUDE).
	flightLogReport(logContext, "Mass " + ROUND(vehicleMass(vehicle, padState) / 1000, 2) + " t (ship " + ROUND(SHIP:MASS, 2) + " t), TWR " + ROUND(liftoffRatio, 2)).
	// the model's thrust on the pad should match what the library finds for the same engines
	LOCAL libraryThrust IS engineStats(liftoffList)["thrustMax"].
	flightLogReport(logContext, "Liftoff thrust " + ROUND(liftoffThrust / 1000, 1) + " kN (library " + ROUND(libraryThrust / 1000, 1) + " kN)").
	IF ABS(liftoffThrust - libraryThrust) > 0.02 * MAX(libraryThrust, 1) flightLogReport(logContext, "WARNING: the two thrusts differ. Check setup.csv before using this run").
	flightLogWrite("Run,Try,Phase,Kind,Start (s),Duration (s),Delta V (m/s),Start Accel (m/s^2),Exhaust Speed (m/s),Start Mass (kg),End Mass (kg),Real Elapsed (s)", phasesPath).
	LOCAL fullPhases IS vehiclePhases(vehicle, padState, settings["MaxG"] * g_0, settings["LimitStep"]).
	simLogPhases(fullPhases, 0, 0, 0).
	flightLogTiming(logContext, "Pad phases").
	LOCAL totalDeltaV IS 0.
	FOR phase IN fullPhases SET totalDeltaV TO totalDeltaV + phase["DeltaV"].
	flightLogReport(logContext, "Vacuum delta V " + ROUND(totalDeltaV) + " m/s in " + fullPhases:LENGTH + " phases, drag area " + ROUND(dragArea, 1) + " m^2").
	flightLogReport(logContext, "Felt g limit " + flightGLimitText(settings["MaxG"]) + " (" + SHIP:CREW():LENGTH + " crew aboard)").
	IF liftoffRatio <= 1 {
		simStop("The ship cannot lift off with the engines of the first stage").
		RETURN.
	}

	// the coasts and the turning that the search works with
	IF turnRateSetting:TYPENAME = "String" {
		SET turnPerSecond TO 3.
		IF NOT isStock() SET turnPerSecond TO 1.5.
	} ELSE SET turnPerSecond TO turnRateSetting.
	LOCAL coastAllowed IS simCoastAllowed().
	SET coastPossible TO coastAllowed AND vehicle["WalkSeparated"].

	// the insertion: direct, or for a high target through a transfer orbit
	LOCAL transferWanted IS orbitAltitude > atmosphereHeight + MAX(transferAbove, transferLowPoint).
	LOCAL transferProblem IS "".
	IF transferWanted SET transferProblem TO simTransferProblem().
	SET transferMode TO transferWanted AND transferProblem = "".
	IF transferMode flightLogReport(logContext, "Insertion through a transfer orbit: engine cutoff at " + distanceToString(atmosphereHeight + transferLowPoint, 1) +
		", a coast to apoapsis, then " + ROUND(simCircDeltaV()) + " m/s to circularize").
	ELSE IF transferWanted flightLogReport(logContext, "Direct insertion, since " + transferProblem).
	IF transferMode AND NOT EXISTS("1:Exec") flightLogReport(logContext, "WARNING: Exec is not on this ship, so the circularization burn is flown only with a connection to the archive").

	LOCAL orbitPeriod IS simSetCoasts().
	IF NOT coastPossible {
		IF NOT vehicle["WalkSeparated"] flightLogReport(logContext, "No engines light after a separation, so only early takeover is tried").
		ELSE flightLogReport(logContext, "Only early takeover is tried: coasting is turned off, or no later stage has RCS to settle the propellant").
	}

	LOCAL settingRows IS LIST(
		LIST("Target altitude (m)", orbitAltitude), LIST("Target speed (m/s)", goalSpeed), LIST("Inclination (deg)", inclinationValue),
		LIST("LAN", CHOOSE lanValue IF useWindow ELSE "Current"), LIST("Inertial azimuth (deg)", azimuth), LIST("Latitude (deg)", latitudeNow),
		LIST("Body", SHIP:BODY:NAME), LIST("Radius (m)", bodyRadius), LIST("Mu", bodyMu), LIST("Pad altitude (m)", padAltitude),
		LIST("Pad speed from rotation (m/s)", surfaceMotion:MAG), LIST("Computed rotation speed (m/s)", VCRS(airSpinAxis, padPosition):MAG),
		LIST("Liftoff mass (kg)", liftoffMass), LIST("Liftoff TWR", liftoffRatio), LIST("Drag area (m^2)", dragArea),
		LIST("Climb speed fraction", speedFraction), LIST("Heading deadband (deg)", headingDeadband),
		LIST("Liftoff stage", liftoffStage),
		LIST("Clearance height (m)", clearanceHeight), LIST("Kick rate (deg/s)", kickRate),
		LIST("Hold timeout (s)", holdTimeout), LIST("g limit", settings["MaxG"]),
		LIST("Long staging wait (s)", stagingLongWait), LIST("Short staging wait (s)", stagingShortWait),
		LIST("Staging reaction (s)", settings["Reaction"]), LIST("Staging command (s)", settings["Command"]),
		LIST("Engine spool up (s)", settings["SpoolUp"]), LIST("Engine spool down (s)", settings["SpoolDown"]), LIST("Engine ignition delay (s)", settings["IgnitionDelay"]),
		LIST("Parts", shipInfo["PartCount"]), LIST("Library liftoff thrust (N)", libraryThrust),
		LIST("Handoff Q (Pa)", handoffQ), LIST("Side load limit (Pa)", sideLoadLimit),
		LIST("Handoff side load limit (Pa)", handoffSideLimit),
		LIST("Correction gain", correctionGain), LIST("Max offset (deg)", maxOffset),
		LIST("Stock rockets", isStock()), LIST("Coast allowed", coastAllowed), LIST("Separation to coast after", vehicle["WalkSeparated"]),
		LIST("Orbit period (s)", orbitPeriod), LIST("Shortest coast (s)", shortestCoast), LIST("Coast max Q (Pa)", coastMaxQ),
		LIST("Transfer orbit above (m over the atmosphere)", transferAbove), LIST("Transfer low point (m over the atmosphere)", transferLowPoint),
		LIST("Transfer orbit used", transferMode), LIST("Predicted swing not flown (deg)", swingSkip),
		LIST("Turn allowance (deg)", turnAllowance), LIST("Turn rate allowed (deg/s)", turnPerSecond),
		LIST("Max burn swing (deg)", maxBurnSwing), LIST("Max side load (Pa)", maxSideLoad), LIST("Error cases flown", flyErrorCases), LIST("Physics warp allowed (level)", physicsWarpPerm), LIST("Cutoff advance (s)", settings["CutoffAdvance"]),
		LIST("IPU", CONFIG:IPU), LIST("Real start (UNIX s)", logContext["RealStart"]), LIST("Time warp rate", KUNIVERSE:TIMEWARP:RATE)).
	FOR settingRow IN settingRows flightLogWrite(flightLogRow(LIST("Setting", settingRow[0], settingRow[1])), setupPath).

	flightLogWrite("Run,Ascent Run,Label,Kick (deg),Coast (s; -1 = early takeover; -2 = climb only),Climb Speed (m/s),Heading (deg),Success,Reason,Kick Start (s)," +
		"Prograde From (s),Hold Timed Out,Max Q (kPa),Max Q Time (s),Max Side Load (kPa),Max Offset (deg),Max Felt Accel (g)," +
		"Stagings,First Staging (s),Handoff Tries,Handoff Time (s),Handoff Altitude (m),Surface Speed (m/s),Flight Path (deg)," +
		"Vertical Speed (m/s),Horizontal Speed (m/s),Apoapsis (m),Handoff Q (Pa),Handoff Side Load (Pa),Plane Distance (m)," +
		"Plane Speed (m/s),Guidance Passes,Time To Go (s),First Pitch (deg),Swing Predicted (deg),Delta V Margin (m/s)," +
		"Turn (deg),Turn Time (s),Turn Allowed (deg),Burn Swing (deg),Cutoff Time (s),Altitude Error (m)," +
		"Vertical Speed Error (m/s),Speed Error (m/s),Lowest Pitch (deg),Final Plane Distance (m),Final Mass (kg)," +
		"Game Compute Time (s),Real Start (s),Real Compute Time (s),Transfer Orbit,Circularization Delta V (m/s),Cutoff Mass (kg)", candidatePath).
	flightLogWrite("Run,Time (s),Phase,Stage Number,Altitude (m),Surface Speed (m/s),Vertical Speed (m/s),Horizontal Speed (m/s)," +
		"Pitch Command (deg),Prograde Pitch (deg),Offset (deg),Q (kPa),Side Load (kPa),Mass (kg),Thrust (kN),Throttle," +
		"Thrust Acceleration (m/s^2),Felt Acceleration (g),g Limit,Plane Distance (m),Plane Speed (m/s),Apoapsis (m)," +
		"Real Elapsed (s)", flightPath).
	flightLogWrite("Run,Kick (deg),Coast (s; -1 = early takeover),Try,Time (s),Altitude (m),Q (Pa),Surface Speed (m/s),Flight Path (deg),Vertical Speed (m/s)," +
		"Horizontal Speed (m/s),Apoapsis (m),Guidance Passes,Time To Go (s),First Pitch (deg),Swing Predicted (deg)," +
		"Delta V Margin (m/s),Side Load (Pa),Turn (deg),Turn Time (s),Burn Swing (deg),Cutoff Time (s),Altitude Error (m)," +
		"Vertical Speed Error (m/s),Speed Error (m/s),Final Mass (kg),Outcome," +
		"Real Start (s),Phases Real (s),Settle Real (s),Flight Real (s)", handoffPath).
	flightLogWrite("Run,Try,Kind,Pass or Time (s),Time To Go (s),Velocity To Go (m/s),Lambda Pitch (deg),Command Pitch (deg)," +
		"Command Yaw (deg),Turn Angle (deg),Delta V Margin (m/s),Altitude (m),Vertical Speed (m/s),Horizontal Speed (m/s)," +
		"Real Elapsed (s)", guidancePath).

	LOCAL kickValues IS kickList.
	IF singleKick >= 0 SET kickValues TO LIST(singleKick).
	LOCAL chosen IS simSearch(kickValues).
	IF transferMode AND NOT chosen:HASKEY("Plan") AND searchStop = "" AND NOT abortRequested {
		flightLogReport(logContext, "No plan through a transfer orbit. Searching for a direct insertion").
		SET transferMode TO FALSE.
		simSetCoasts().
		SET headingGuess TO normalizeAngle360(azimuth).
		SET chosen TO simSearch(kickValues).
	}
	IF abortRequested {
		simStop("Aborted").
		RETURN.
	}
	IF NOT chosen:HASKEY("Plan") {
		IF searchStop <> "" {
			simStop(searchStop).
			RETURN.
		}
		IF lowestApoapsis < 1E12 AND lowestApoapsis > overshootRatio * orbitAltitude flightLogReport(logContext, "The first stages throw the ship too high: at every takeover its apoapsis was at least " +
			distanceToString(lowestApoapsis, 1) + ", for an orbit at " + distanceToString(orbitAltitude, 1) + ". Limit their thrust, or aim higher").
		simStop("No plan within the limits was found. See " + candidatePath).
		RETURN.
	}

	LOCAL plan IS chosen["Plan"].
	// the checks of a plan that failed one stopped there, so fly them all to know how it stands
	IF chosen["Passes"] < checkCases:LENGTH {
		flightLogReport(logContext, "No plan passed every error case. All of them for the best:").
		SET chosen["Passes"] TO simChecks(plan, FALSE).
	}
	LOCAL pathRows IS LIST("Planned path columns,Surface Speed (m/s),Flight Path (deg)").
	LOCAL pathIndex IS 0.
	UNTIL pathIndex >= plan["PathSpeed"]:LENGTH {
		pathRows:ADD(flightLogRow(LIST("Planned path", plan["PathSpeed"][pathIndex], plan["PathAngles"][pathIndex]))).
		SET pathIndex TO pathIndex + 1.
	}
	burnLogFlush(setupPath, pathRows, TRUE).

	SET flightPlan TO chosen.
	flightLogReport(logContext, "---- Plan (run " + plan["Run"] + ") ----").
	flightLogReport(logContext, "Climb to " + ROUND(plan["ClimbSpeed"], 1) + " m/s, kick " + ROUND(plan["Kick"], 2) + " deg, heading " + ROUND(plan["Heading"], 2)).
	IF plan["Coast"] >= 0 flightLogWrite("Setting,Coast before stage," + plan["CoastStage"], setupPath).
	IF plan["Coast"] < 0 {
		IF hasAtmosphere flightLogReport(logContext, "Early takeover: guidance takes over as soon as the air is thin enough").
		ELSE flightLogReport(logContext, "Early takeover: guidance is tried from the end of the vertical climb on, since there is no air to wait for").
	} ELSE flightLogReport(logContext, "Takeover after separation, " + plan["Coast"] + " s coast: the engines after it light that much later than usual").
	flightLogReport(logContext, "Guidance takes over at " + timeToString(plan["HandoffTime"], 1) + ", " + distanceToString(plan["HandoffAltitude"], 1) + ", attempt " + plan["Tries"]).
	flightLogReport(logContext, "Turn " + ROUND(plan["Turn"]) + " deg, " + ROUND(plan["TurnTime"], 1) + " s before the engines push").
	flightLogReport(logContext, "Swing in the burn " + ROUND(plan["BurnSwing"]) + " deg, lowest pitch " + ROUND(plan["LowestPitch"])).
	IF plan["Transfer"] {
		flightLogReport(logContext, "Cutoff at " + timeToString(plan["CutoffTime"], 1) + " with " + ROUND(plan["CutoffMass"] / 1000, 2) + " t, in the transfer orbit").
		flightLogReport(logContext, "Then " + ROUND(plan["CircDeltaV"]) + " m/s at apoapsis (a node, flown by Exec), " + ROUND(plan["FinalMass"] / 1000, 2) + " t in orbit").
		IF plan["CircAccel"] > settings["MaxG"] * g_0 * 1.01 flightLogReport(logContext, "NOTE: the circularization burn can reach " + ROUND(plan["CircAccel"] / g_0, 2) + " g, since Exec does not hold the g limit").
	} ELSE flightLogReport(logContext, "Cutoff at " + timeToString(plan["CutoffTime"], 1) + " with " + ROUND(plan["FinalMass"] / 1000, 2) + " t").
	flightLogReport(logContext, "Max Q " + ROUND(plan["MaxQ"] / 1000, 1) + " kPa, delta V to spare " + ROUND(plan["Margin"]) + " m/s").
	LOCAL checkText IS chosen["Passes"] + " of " + checkCases:LENGTH + " error cases passed".
	IF checkCases:LENGTH = 0 SET checkText TO "No error cases were flown".
	flightLogReport(logContext, checkText).
	IF chosen["Passes"] < checkCases:LENGTH flightLogReport(logContext, "WARNING: not every error case passed. Check candidates.csv before flying this plan").
	IF plan["Coast"] >= 0 AND NOT isStock() flightLogReport(logContext, "NOTE: the coast needs ullage before the ignition").
	flightLogReport(logContext, "Peak felt acceleration " + ROUND(plan["MaxAccel"], 2) + " g").
	IF plan["MaxExcess"] > 0.05 flightLogReport(logContext, "NOTE: up to " + ROUND(plan["MaxExcess"], 2) + " g over the limit. The engines cannot throttle low enough").
	flightLogTiming(logContext, "Finished").
	flightLogReport(logContext, "Simulation took " + realTimeToString(flightLogElapsed(logContext)) + " real, " + timeToString(TIME:SECONDS - logContext["GameStart"]) + " of game time").
	IF connectionToKSC() PRINT "Logs: " + logBase.
	SET loopMessage TO "launchUPFG: kick " + ROUND(plan["Kick"], 2) + " deg, " + simCoastText(plan["Coast"]) + ", " +
		ROUND(plan["FinalMass"] / 1000, 2) + " t in orbit. " + checkText.
}

simMain().
SET resultsShown TO TIME:SECONDS.
alertOperator().		// beep and wait, so that the result can be read
IF flightPlan:HASKEY("Plan") {
	LOCAL goAhead IS flightConfirm(flightPlan["Passes"]).
	IF goAhead AND useWindow SET goAhead TO flightWaitForWindow().
	IF goAhead flightRun(flightPlan["Plan"]).
	ELSE PRINT "Not launched".
}
