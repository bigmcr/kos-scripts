@LAZYGLOBAL OFF.
CLEARSCREEN.

// Suicide burn by simulation. The burn is a full throttle burn against the surface velocity, simulated with simulateTrajectory
// (RK4 in two body gravity, librarySolvers.ks), and the time of its ignition is searched for (landBurnSolve) as the latest at which the simulated burn
// stops at least margin meters above the ground (engine spool and the abort key are those of simulateTrajectory). The ship stages during
// the burn, braking and descent when stageIfNeeded's rules ask for it, but never a staging that would drop a landing leg, a wheel or
// this processor (landBurnKeepStage). When the vehicle model (libraryVehicle.ks) has such a staging, or a drop, in the burn, the
// simulation flies its stage list. Otherwise it burns the current engines with the mass of the ship as it is and all of the propellant
// that they can reach, crossfeed included.
//
// The model works in the inertial frame of the body (positions and velocities relative to the body, not rotating). The thrust
// follows the velocity relative to the surface, which is the inertial velocity minus the rotation of the body at the ship. The ground
// under the end of the burn is looked up where the body will have rotated to by then.
//
// With an atmosphere the simulation has drag (stock only) and the thrust at the air pressure, and simulates the flight before the
// ignition too. Nothing about the drag is kept for a ship: the shape of the drag over the Mach number is a general one
// (libraryFlightSim.ks), and its size is a low estimate from the ship's box. Too little drag lights the engine early, which is safe;
// too much lights it late. In an atmosphere the burn is planned at planThrottle, not at full throttle. It is flown at planThrottle or
// more: more when the surface speed is above the planned speed at the altitude. More drag than planned would stop the ship high up, so
// the planned part of the throttle fades out, in the braking too, as the deceleration that would stop the ship at the margin, with no
// help from drag, falls from landBurnFadeHigh to landBurnFadeLow of what the planned throttle gives beyond gravity (landBurnFade). Gravity
// is left out of both, so that an engine that is barely stronger than it does not hover the ship down. From the ignition to the drop the throttle never
// goes to zero, so that the landing takes one ignition (RealFuels limits them). Engines with a minimum throttle give that much thrust at
// zero throttle: the script works in shares of full thrust and turns them into throttle settings (landBurnThrottleFor), and the
// simulation does not plan below the minimum. A ship whose least thrust is more than its weight cannot descend under power: the braking
// then goes on to 2 m above the ground (or the margin, if less), and the engine is shut down there. In an atmosphere, should such a ship be set to stop
// high up before that, and its engines can be lit again, they are shut down to fall and lit lower (landBurnShutdown): the one case in
// which a landing takes a second ignition. It is reliable up to a least thrust of about 70% of full thrust. The first plan takes a low
// estimate of the drag from the size of the ship; while the ship falls with its engines off the drag is measured, and the ignition is
// worked out once more with it. The drag is measured on the way
// for the log only. Start the script above the atmosphere if possible. The drag is for the ship engine first.
//
// Logs (0:Logs/, written while there is a connection to the archive, see landBurnLogHeaders for the columns): RK4Result.csv (one row per
// run: the prediction against what the burn did), RK4Flight.csv (the ship while it waits and burns), RK4Predicted.csv (the simulated burn),
// RK4Events.csv (the solve, the stages, the warp, the ignition, the cutoff) and RK4Steps.csv (each simulation of the ignition search).
// When the solve finds no impact on the path (a rising suborbital arc, say) no burn is made.
//
// PARAMETER margin - meters above the ground that the bottom of the ship has when the braking ends (and the descent to the ground begins).
// PARAMETER solveOnly - TRUE to only load the functions below (testSuicideBurnScan.ks uses them) and not to burn.
// PARAMETER reserve - meters that the open loop burn is aimed higher than the margin, so that the closed loop braking that follows has
//		room to correct the error of the prediction. The full throttle burn lasts longer the smaller this is, and so does the share of the
//		burn that is at full throttle. 0 by default. The ship's steering trails retrograde, which the simulation does not have in it: with
//		no correction the logged flights would have ended 23 to 38 m below the prediction. landBurnLeadSteering corrects that.
// PARAMETER handoffGravities - the surface speed at which the full throttle burn ends and the closed loop braking begins, as a multiple of
//		the surface gravity of the body (the unit is seconds: the speed that gravity gives in that time). 15 is 40 m/s on Moho and 0.7 m/s on Gilly.
// PARAMETER touchdown - TRUE to go on to land the ship after the braking (the same descent as KerbalLandVac.ks, with its speeds scaled down
//		for surface gravity below Moho's; where that would make the slowest speed less than 1 m/s there is no powered descent and the ship
//		drops, standing square to the slope of the ground), FALSE to end it when the ship has stopped margin meters above the ground.
// PARAMETER ullage - seconds that the RCS fires forward before the ignition to settle the propellant, as in Exec.ks. 0 for none, and not
//		done in stock (isStock), where engines need none.
PARAMETER margin IS 10.
PARAMETER solveOnly IS FALSE.
PARAMETER reserve IS 0.
PARAMETER handoffGravities IS 15.
PARAMETER touchdown IS TRUE.
PARAMETER ullage IS 5.

// the share of full throttle that a burn in an atmosphere is planned at, the rest is there to correct its errors with
GLOBAL landBurnPlanThrottle IS 0.9.
// in an atmosphere the throttle fades to idle as the deceleration that stops the ship at the margin, with drag left out, falls from the
// second of these to the first, as shares of what the planned throttle gives beyond gravity
GLOBAL landBurnFadeLow IS 0.6.
GLOBAL landBurnFadeHigh IS 0.9.
// the least throttle from the ignition to the drop: zero shuts the engine down in RealFuels, and lighting it again takes an ignition
GLOBAL landBurnMinThrottle IS 0.01.
// there is no fade within this many meters above the margin, where there is little room for the thrust to come back late
GLOBAL landBurnFadeFloor IS 30.

IF NOT solveOnly {
	updateShipInfo().
	LOCAL surfaceGravity IS SHIP:BODY:MU / SHIP:BODY:RADIUS^2.
	LOCAL handoffSpeed IS handoffGravities * surfaceGravity.
	// the braking takes no account of drag, so in an atmosphere the burn follows its plan down to a speed where the drag is small
	IF SHIP:BODY:ATM:EXISTS SET handoffSpeed TO MIN(handoffSpeed, 4 * surfaceGravity).
	// the speeds of the final descent were set on Moho (2.7 m/s^2): in less gravity they are scaled down by the same ratio, and when the
	// slowest of them (2 m/s on Moho) would be under 1 m/s there is no powered descent
	LOCAL descentScale IS MIN(1, surfaceGravity / 2.7).
	LOCAL poweredDescent IS 2 * descentScale >= 1.
	// the closed loop braking ends at this speed (m/s), for the descent to take over
	LOCAL brakeEndSpeed IS MIN(5, handoffSpeed / 2).
	// with no powered descent after it, the braking has to take out the speed itself
	IF NOT poweredDescent SET brakeEndSpeed TO MIN(brakeEndSpeed, 1).
	CLEARSCREEN.
	landBurnRow(0, "SUICIDE BURN - simulation starting").
	landBurnRow(1, "Finding the latest ignition (End aborts)").
	landBurnRow(2, "Aim: " + (margin + reserve) + " m above nearby ground").

	// the ullage, checked now while there is time to do something about it. A burn is not stopped for it, since not every engine needs it
	LOCAL ullageTime IS ullage.
	IF isStock() SET ullageTime TO 0.
	LOCAL ullageStatus IS "not needed".
	IF ullageTime > 0 {
		LOCAL ullageCheck IS ullageFuelCheck(ullageTime).
		IF ullageCheck["Message"] = "None" SET ullageStatus TO "the RCS can fire for " + ullageTime + " s".
		ELSE SET ullageStatus TO "WARNING: " + ullageCheck["Message"].
	}
	landBurnRow(3, "Ullage: " + ullageStatus).

	// the solar panels are retracted for the atmosphere, now or on the way down to it (landBurnStowPanels)
	LOCAL solarStow IS LEXICON("done", FALSE).
	LOCAL stowedAtStart IS landBurnStowPanels(solarStow).

	// the earliest ignition leaves time for the ullage
	LOCAL burnInfo IS landBurnSolve(margin + reserve, 12 + ullageTime).
	LOCAL logModel IS burnInfo["model"].
	LOCAL ignitionAt IS burnInfo["startTime"].
	landBurnFuelWarning(burnInfo).
	IF stowedAtStart landBurnNote(logModel, "panels", "solar panels retracted at the start, for the atmosphere").
	landBurnNote(logModel, "ullage", ullageTime + " s; " + ullageStatus).
	// every key of the result row, in the order of its columns, so that the rows of different runs line up
	LOCAL record IS LEXICON().
	FOR recordKey IN LIST("Margin", "Reserve", "Handoff Speed Setting", "Converged", "Reason", "Predicted Ignition UT", "Actual Ignition UT", "Ignition Delay", "Predicted Burn Time", "Predicted End Height", "Predicted End Latitude", "Predicted End Longitude", "Predicted Point Terrain", "Predicted Highest Terrain", "Mass At Ignition", "Height At Ignition", "Surface Speed At Ignition", "Search Seconds", "Simulations", "Center Offset", "Cutoff Reason", "Handoff UT", "Handoff Height", "Handoff Surface Speed", "Handoff Vertical Speed", "Brake Stop UT", "Brake Stop Height", "Brake Stop Surface Speed", "Brake Stop Vertical Speed", "Actual Terrain Under Ship", "Latitude", "Longitude", "Touchdown UT", "Touchdown Surface Speed", "Touchdown Latitude", "Touchdown Longitude", "Touchdown Status", "Mass At End", "Max Steering Error", "Physics Warp Level") { record:ADD(recordKey, ""). }
	LOCAL endNow IS FALSE.

	SAS OFF.
	RCS OFF.
	SET globalThrottle TO 0.
	setLockedThrottle(TRUE).
	SET globalSteer TO -VELOCITY:SURFACE.
	setLockedSteering(TRUE).
	CLEARSCREEN.
	LOCAL panel IS LEXICON(
		"profile", burnInfo["profile"],
		"startUT", ignitionAt,
		"plannedBurn", burnInfo["burnTime"],
		"stopSpot", SHIP:BODY:GEOPOSITIONLATLNG(burnInfo["endGround"]["lat"], burnInfo["endGround"]["lng"]),
		"margin", margin,
		"exhaustSpeed", logModel["stages"][0]["thrust"] / logModel["stages"][0]["flowRate"],
		"propellant", logModel["stages"][0]["propellant"],
		"massAtStart", logModel["stages"][0]["wetMass"],
		"layout", "",
		"nextUT", 0,
		"slopeUT", 0,
		"slope", LEXICON("slope", 0, "downhill", 0, "terrain", 0)).

	// with a staging to come, the first of the simulated stages may be only part of what the engines now lit can burn
	IF logModel["staged"] SET panel["propellant"] TO MAX(0, landBurnAccessiblePropellant(shipInfo["CurrentStage"]["Engines"])).

	// with no impact on the path (a rising suborbital arc, say), no ignition that ends below the margin before the impact, or an earliest
	// ignition that already ends too low ("too late"), the burn would not work and no burn is made
	LOCAL aborted IS burnInfo["reason"] = "no impact" OR burnInfo["reason"] = "never fails" OR burnInfo["reason"] = "too late".
	// warp to 30 s before the ignition (time to turn the ship, which can not be done in warp), or earlier to leave time before the ullage; the End key stops
	// the warp and leaves without burning
	LOCAL warpLead IS MAX(30, ullageTime + 10).
	LOCAL warpEndUT IS 0.
	LOCAL nextSampleUT IS 0.
	// in an atmosphere the drag is measured on the way down, and the ignition is worked out again with it (landBurnCoastDrag)
	LOCAL coastDrag IS LEXICON("measure", LEXICON("UT", 0), "samples", LIST(), "area", 0, "ready", FALSE, "done", aborted OR NOT logModel:HASKEY("dragEnv")).
	// warpToTime (library.ks) takes the warp up again if it is interrupted. It does not return until the time, and calls this on
	// every pass to know whether to stop, which is also what keeps the countdown and the log going
	LOCAL warpCheck IS {
		IF landBurnStowPanels(solarStow) landBurnNote(logModel, "panels", "solar panels retracted for the atmosphere, height " + ROUND(heightAboveGround()) + " m").
		landBurnWaitPanel(panel, burnInfo, warpEndUT, ignitionAt, FALSE).
		// engine first, which in an atmosphere is how the drag of the simulation was measured
		SET globalSteer TO -VELOCITY:SURFACE.
		IF TIME:SECONDS >= nextSampleUT {
			landBurnSample(logModel, "wait", ignitionAt).
			SET nextSampleUT TO TIME:SECONDS + 5.
		}
		RETURN abortKeyPressed() OR landBurnCoastDrag(coastDrag, logModel, burnInfo["seconds"], ignitionAt, ullageTime).
	}.
	LOCAL warpToIgnition IS {
		IF ignitionAt - TIME:SECONDS > warpLead + 15 {
			SET warpEndUT TO ignitionAt - warpLead.
			landBurnNote(logModel, "warp", "to " + warpEndUT + " from " + TIME:SECONDS).
			warpToTime(warpEndUT, warpCheck).
		}
	}.
	IF NOT aborted warpToIgnition:CALL().
	LOCAL ullageOn IS FALSE.
	IF aborted landBurnWaitPanel(panel, burnInfo, warpEndUT, ignitionAt, TRUE).
	UNTIL TIME:SECONDS >= ignitionAt OR aborted {
		IF landBurnStowPanels(solarStow) landBurnNote(logModel, "panels", "solar panels retracted for the atmosphere, height " + ROUND(heightAboveGround()) + " m").
		// nothing but the wait in the last second, so that the ignition is not held up by the terminal or the log
		IF ignitionAt - TIME:SECONDS > 1 {
			landBurnWaitPanel(panel, burnInfo, warpEndUT, ignitionAt, FALSE).
			IF TIME:SECONDS >= nextSampleUT {
				landBurnSample(logModel, "wait", ignitionAt).
				SET nextSampleUT TO TIME:SECONDS + 5.
			}
			IF NOT ullageOn AND landBurnCoastDrag(coastDrag, logModel, burnInfo["seconds"], ignitionAt, ullageTime) {
				SET coastDrag["done"] TO TRUE.
				// the solve takes a while, so no warp during it
				SET KUNIVERSE:TIMEWARP:WARP TO 0.
				WAIT UNTIL KUNIVERSE:TIMEWARP:RATE <= 1.
				CLEARSCREEN.
				landBurnRow(0, "SUICIDE BURN - working out the ignition again with the drag measured").
				LOCAL newInfo IS landBurnSolve(margin + reserve, landBurnSolveTime(burnInfo["seconds"]) + ullageTime, coastDrag["area"], logModel["runStart"]).
				LOCAL oldArea IS logModel["dragEnv"]["Scale"].
				landBurnFuelWarning(newInfo).
				IF newInfo["converged"] AND newInfo["startTime"] > TIME:SECONDS + ullageTime + 1 {
					landBurnNote(logModel, "new plan", "ignition " + ROUND(newInfo["startTime"] - ignitionAt, 2) + " s after the first plan's, drag size " + ROUND(newInfo["model"]["dragEnv"]["Scale"], 2) + " m2").
					landBurnFlush(logModel).
					SET burnInfo TO newInfo.
					SET logModel TO newInfo["model"].
					SET ignitionAt TO newInfo["startTime"].
					SET panel["profile"] TO newInfo["profile"].
					SET panel["startUT"] TO ignitionAt.
					SET panel["plannedBurn"] TO newInfo["burnTime"].
					SET panel["stopSpot"] TO SHIP:BODY:GEOPOSITIONLATLNG(newInfo["endGround"]["lat"], newInfo["endGround"]["lng"]).
					SET panel["exhaustSpeed"] TO logModel["stages"][0]["thrust"] / logModel["stages"][0]["flowRate"].
					SET panel["massAtStart"] TO logModel["stages"][0]["wetMass"].
					IF NOT logModel["staged"] SET panel["propellant"] TO logModel["stages"][0]["propellant"].
				} ELSE IF newInfo["reason"] = "too late" AND coastDrag["area"] < oldArea {
					// less drag than planned (as measured, before the share of it that a new plan takes), and already past the latest ignition: the
					// burn is lit at once. With as much drag as planned or more, the first plan is safe and stays
					SET ignitionAt TO MIN(ignitionAt, TIME:SECONDS + ullageTime + 0.5).
					landBurnNote(logModel, "new plan", "less drag than planned and too late for a new one: lighting at once").
				} ELSE {
					landBurnNote(logModel, "new plan", "not used (" + newInfo["reason"] + "), the first plan stays").
				}
				CLEARSCREEN.
				SET panel["layout"] TO "".
				warpToIgnition:CALL().
			}
		}
		SET globalSteer TO -VELOCITY:SURFACE.
		IF ullageTime > 0 AND NOT ullageOn AND ignitionAt - TIME:SECONDS <= ullageTime {
			RCS ON.
			SET SHIP:CONTROL:FORE TO 1.
			SET ullageOn TO TRUE.
			landBurnNote(logModel, "ullage start", ROUND(ignitionAt - TIME:SECONDS, 2) + " s before the ignition").
		}
		IF abortKeyPressed() {
			SET KUNIVERSE:TIMEWARP:WARP TO 0.
			SET aborted TO TRUE.
			landBurnNote(logModel, "abort", "the abort key before ignition").
		}
		WAIT 0.
	}
	// the throttle goes up in the same pass that finds the time, before anything else, as in Exec.ks
	IF NOT aborted SET globalThrottle TO landBurnThrottleFor(logModel["planThrottle"]).
	IF ullageOn {
		SET SHIP:CONTROL:FORE TO 0.
		RCS OFF.
	}

	LOCAL burnStartUT IS TIME:SECONDS.
	LOCAL cutoffReason IS "".
	LOCAL maxSteerError IS 0.
	// what the steering is aimed ahead of retrograde by, see landBurnLeadSteering
	LOCAL steerLead IS LEXICON("correction", V(0, 0, 0), "UT", burnStartUT).
	LOCAL physicsWarpUsed IS 0.
	LOCAL ignitionMass IS SHIP:MASS * 1000.
	LOCAL ignitionHeight IS heightAboveGround().
	LOCAL ignitionSpeed IS VELOCITY:SURFACE:MAG.
	SET record["Margin"] TO margin.
	SET record["Reserve"] TO reserve.
	SET record["Handoff Speed Setting"] TO handoffSpeed.
	SET record["Converged"] TO burnInfo["converged"].
	SET record["Reason"] TO burnInfo["reason"].
	SET record["Predicted Ignition UT"] TO ignitionAt.
	SET record["Actual Ignition UT"] TO burnStartUT.
	SET record["Ignition Delay"] TO burnStartUT - ignitionAt.
	SET record["Predicted Burn Time"] TO burnInfo["burnTime"].
	SET record["Predicted End Height"] TO burnInfo["endHeight"].
	SET record["Predicted End Latitude"] TO burnInfo["endGround"]["lat"].
	SET record["Predicted End Longitude"] TO burnInfo["endGround"]["lng"].
	SET record["Predicted Point Terrain"] TO burnInfo["endGround"]["point"].
	SET record["Predicted Highest Terrain"] TO burnInfo["endGround"]["envelope"].
	SET record["Mass At Ignition"] TO ignitionMass.
	SET record["Height At Ignition"] TO ignitionHeight.
	SET record["Surface Speed At Ignition"] TO ignitionSpeed.
	SET record["Search Seconds"] TO burnInfo["seconds"].
	SET record["Simulations"] TO burnInfo["evaluations"].
	SET record["Center Offset"] TO logModel["centerOffset"].
	// the sampling of the ship's state in the flight log
	LOCAL sampleEvery IS 0.25.

	// the staging in flight, see landBurnStaging
	// whether the engines are shut down to fall, see landBurnShutdown
	LOCAL engineCut IS LEXICON("off", FALSE, "relit", FALSE, "rcs", FALSE, "quietUT", 0, "nextUT", 0, "share", 1, "delay", logModel["startDelay"] + logModel["spoolUp"],
		"ullage", ullageTime, "model", logModel, "measure", LEXICON("UT", 0), "area", 0, "allowed", FALSE, "offUT", 0, "stopped", FALSE).
	// a shutdown is for a landing through an atmosphere only: the height that the drag stops the ship at is what a plan can miss
	IF SHIP:BODY:ATM:EXISTS AND logModel:HASKEY("dragEnv") {
		SET engineCut["area"] TO logModel["dragEnv"]["Scale"].
		SET engineCut["allowed"] TO touchdown.
	}
	LOCAL stagingState IS LEXICON("keepStage", logModel["keepStage"], "thrustSeen", FALSE, "refresh", FALSE, "nextUT", 0, "resourcesUT", 0, "waiting", FALSE, "quietUT", 0,
		"model", logModel, "panel", panel, "startUT", burnStartUT).

	// 1. the full throttle burn (open loop), in physics warp for most of it, until the speed is down to the handoff speed
	IF NOT aborted {
		GEAR ON.
		LOCAL lastStage IS STAGE:NUMBER.
		SET panel["startUT"] TO burnStartUT.
		LOCAL lastThrust IS 0.
		LOCAL nextThrustUT IS 0.
		LOCAL startLogged IS FALSE.
		// physics warp (up to the level that library.ks allows, physicsWarpPerm) from 2 s after the ignition until the ship is within 10 s
		// of the handoff speed, so that the end of the burn is flown at normal speed. It is also off from 5 s before each staging that
		// the simulation has, until 2 s after the thrust is back from it (or 10 s past its time when it has not happened). Once
		// it is stopped by hand it is not started again
		LOCAL physicsOn IS FALSE.
		LOCAL physicsDone IS physicsWarpPerm <= 0.
		LOCAL stagingTimes IS landBurnStagingTimes(logModel).
		LOCAL stagingNext IS 0.											// the index in stagingTimes of the staging to come
		LOCAL holdStage IS -1.											// the stage number when the warp was held for it, -1 when it is not
		LOCAL resumeUT IS 0.
		landBurnNote(logModel, "ignition", "predicted " + ignitionAt + " actual " + burnStartUT + " height " + ROUND(ignitionHeight, 1) + " m, surface speed " + ROUND(ignitionSpeed, 2) + " m/s, stage " + lastStage).
		SET nextSampleUT TO 0.
		// with an atmosphere the burn follows the planned speed at each altitude, and may take longer than planned
		LOCAL followPlan IS logModel:HASKEY("air").
		LOCAL burnLimit IS burnInfo["burnTime"] + 15.
		IF followPlan SET burnLimit TO 2 * burnInfo["burnTime"] + 60.
		LOCAL noRoom IS FALSE.
		UNTIL ((TIME:SECONDS >= ignitionAt + burnLimit) OR (VELOCITY:SURFACE:MAG <= handoffSpeed) OR (VERTICALSPEED > 0 AND NOT engineCut["off"]) OR noRoom) {
			landBurnNoRailsWarp(logModel).
			landBurnThrustCheck(logModel).
			IF followPlan {
				LOCAL speedError IS VELOCITY:SURFACE:MAG - landBurnPlanSpeed(panel["profile"], SHIP:ALTITUDE).
				LOCAL accelMax IS MAX(0.001, landBurnFullAccel()).
				// the planned throttle, faded out when the ship is set to stop high, plus what takes out speed above the plan over 2 s
				LOCAL fade IS landBurnFade(margin, accelMax).
				SET globalThrottle TO landBurnThrottleFor(logModel["planThrottle"] * fade + MAX(0, speedError) / (2 * accelMax)).
				// the terrain may be higher than where the plan ends: the braking takes over while the thrust can still stop the ship
				LOCAL gravityNow IS SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2.
				// (looked at only near the end, where the drag is small: half of it is counted, since it falls with the speed)
				IF VELOCITY:SURFACE:MAG < 2 * handoffSpeed {
					LOCAL dragAccel IS dragForceAt(logModel["dragEnv"], SHIP:ALTITUDE, VELOCITY:SURFACE:MAG) / (SHIP:MASS * 1000).
					IF VELOCITY:SURFACE:MAG^2 / (2 * MAX(0.1, heightAboveGround() - margin)) > 0.98 * accelMax - gravityNow + dragAccel / 2 SET noRoom TO TRUE.
				}
				// close to the ground, with more to take out than full throttle and all of the present drag can: no plan matters then
				IF heightAboveGround() < -VERTICALSPEED * 15 {
					LOCAL presentDrag IS dragForceAt(logModel["dragEnv"], SHIP:ALTITUDE, VELOCITY:SURFACE:MAG) / (SHIP:MASS * 1000).
					IF VELOCITY:SURFACE:MAG^2 / (2 * MAX(0.1, heightAboveGround() - margin)) > accelMax - gravityNow + presentDrag SET globalThrottle TO 1.
				}
				LOCAL cutThrottle IS landBurnShutdown(engineCut, margin).
				IF cutThrottle >= 0 {
					SET globalThrottle TO cutThrottle.
					SET physicsDone TO TRUE.
				}
				LOCAL phaseText IS "FOLLOWING THE PLAN until ".
				IF fade < 1 SET phaseText TO "EASING OFF, ending high, until ".
				IF engineCut["off"] SET phaseText TO "ENGINE OFF, to light again, until ".
				landBurnPanel(panel, phaseText + ROUND(handoffSpeed, 1) + " m/s", "Speed above plan " + screenNumber(speedError, 1, 7) + " m/s, throttle " + screenNumber(100 * globalThrottle, 0, 4) + "%").
			} ELSE {
				landBurnPanel(panel, "FULL THROTTLE until " + ROUND(handoffSpeed, 1) + " m/s", "").
				SET globalThrottle TO 1.
			}
			SET globalSteer TO landBurnLeadSteering(steerLead).
			// an engine that is off looks to the staging rules like one that is spent
			IF NOT engineCut["off"] AND TIME:SECONDS >= engineCut["quietUT"] landBurnStaging(stagingState).
			LOCAL steerError IS VANG(SHIP:FACING:FOREVECTOR, -VELOCITY:SURFACE).
			IF steerError > maxSteerError SET maxSteerError TO steerError.
			IF STAGE:NUMBER <> lastStage {
				landBurnNote(logModel, "stage", "number " + lastStage + " to " + STAGE:NUMBER + ", " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn, height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s").
				SET lastStage TO STAGE:NUMBER.
			}
			// when the thrust started, from the propellant used a second into the burn: to check the start delay that the simulation has
			IF NOT startLogged AND TIME:SECONDS - ignitionAt >= 1 {
				SET startLogged TO TRUE.
				LOCAL fullFlowTime IS (ignitionMass - SHIP:MASS * 1000) / logModel["stages"][0]["flowRate"].
				landBurnNote(logModel, "thrust start", ROUND(TIME:SECONDS - ignitionAt - fullFlowTime, 3) + " s after the planned ignition; the simulation has " + ROUND(logModel["startDelay"], 3) + " s").
			}
			IF TIME:SECONDS >= nextThrustUT {
				LOCAL thrustNow IS landBurnEngineThrust()[0].
				IF lastThrust > 0 AND thrustNow < 0.5 * lastThrust landBurnNote(logModel, "thrust drop", ROUND(lastThrust / 1000, 1) + " kN to " + ROUND(thrustNow / 1000, 1) + " kN, " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn").
				IF thrustNow > 0 AND thrustNow > 2 * lastThrust landBurnNote(logModel, "thrust rise", ROUND(lastThrust / 1000, 1) + " kN to " + ROUND(thrustNow / 1000, 1) + " kN, " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn").
				SET lastThrust TO thrustNow.
				SET nextThrustUT TO TIME:SECONDS + 0.1.
			}
			IF NOT physicsDone {
				// whether the warp is held for a staging
				IF stagingNext < stagingTimes:LENGTH {
					LOCAL sinceIgnition IS TIME:SECONDS - burnStartUT.
					IF holdStage < 0 {
						IF sinceIgnition >= stagingTimes[stagingNext] - 5 SET holdStage TO STAGE:NUMBER.
					} ELSE {
						IF STAGE:NUMBER = holdStage OR lastThrust <= 0 SET resumeUT TO 0.
						ELSE IF resumeUT = 0 SET resumeUT TO TIME:SECONDS + 2.
						IF (resumeUT > 0 AND TIME:SECONDS >= resumeUT) OR sinceIgnition > stagingTimes[stagingNext] + 10 {
							SET stagingNext TO stagingNext + 1.
							SET holdStage TO -1.
							SET resumeUT TO 0.
						}
					}
				}
				// the time until the handoff speed: the speed above it over the acceleration that the thrust gives
				LOCAL timeToHandoff IS 1E9.
				IF lastThrust > 0 SET timeToHandoff TO MAX(0, VELOCITY:SURFACE:MAG - handoffSpeed) / (lastThrust / (SHIP:MASS * 1000)).
				// warp that the operator has stopped or slowed stays that way for the rest of the burn (a stop that landBurnStaging made
				// for a staging is not that, and it is taken up again)
				IF physicsOn AND KUNIVERSE:TIMEWARP:WARP < physicsWarpPerm {
					SET physicsOn TO FALSE.
					IF NOT stagingState["waiting"] {
						SET physicsDone TO TRUE.
						landBurnNote(logModel, "physics warp off", "stopped or slowed by hand, " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn").
					}
				}
				IF timeToHandoff < 10 OR abortKeyPressed() SET physicsDone TO TRUE.
				IF physicsOn {
					IF physicsDone OR holdStage >= 0 OR stagingState["waiting"] {
						SET KUNIVERSE:TIMEWARP:WARP TO 0.
						SET physicsOn TO FALSE.
						landBurnNote(logModel, "physics warp off", ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn, " + ROUND(timeToHandoff, 1) + " s from the handoff, height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s").
					}
				} ELSE IF NOT physicsDone AND holdStage < 0 AND NOT stagingState["waiting"] AND TIME:SECONDS >= stagingState["quietUT"] AND TIME:SECONDS - burnStartUT >= 2 AND lastThrust > 0 AND timeToHandoff > 20 {
					SET KUNIVERSE:TIMEWARP:MODE TO "PHYSICS".
					SET KUNIVERSE:TIMEWARP:WARP TO physicsWarpPerm.
					SET physicsOn TO TRUE.
					SET physicsWarpUsed TO physicsWarpPerm.
					landBurnNote(logModel, "physics warp on", "level " + physicsWarpPerm + ", " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn, " + ROUND(timeToHandoff, 1) + " s from the handoff").
				}
			}
			IF TIME:SECONDS >= nextSampleUT {
				landBurnSample(logModel, "burn", burnStartUT).
				SET nextSampleUT TO TIME:SECONDS + sampleEvery.
			}
			WAIT 0.
		}
		// the warp is always back to normal at the handoff. The mode is left alone here: a physics warp takes a couple of seconds to
		// slow down, and switching to on rails before it has would stop the thrust of the engines for that long
		SET KUNIVERSE:TIMEWARP:WARP TO 0.
		IF noRoom SET cutoffReason TO "no room left above the ground for the plan".
		ELSE IF TIME:SECONDS >= ignitionAt + burnLimit SET cutoffReason TO "burn time limit reached".
		ELSE IF VELOCITY:SURFACE:MAG <= handoffSpeed SET cutoffReason TO "handoff speed".
		ELSE SET cutoffReason TO "vertical speed above 0".
		landBurnNote(logModel, "handoff", cutoffReason + ", " + ROUND(TIME:SECONDS - burnStartUT, 2) + " s into the burn, height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s, vertical speed " + ROUND(VERTICALSPEED, 2) + " m/s, steering lead " + ROUND(ARCTAN(steerLead["correction"]:MAG), 3) + " deg").
		SET record["Cutoff Reason"] TO cutoffReason.
		SET record["Handoff UT"] TO TIME:SECONDS.
		SET record["Handoff Height"] TO heightAboveGround().
		SET record["Handoff Surface Speed"] TO VELOCITY:SURFACE:MAG.
		SET record["Handoff Vertical Speed"] TO VERTICALSPEED.
		landBurnSample(logModel, "handoff", burnStartUT).
	}

	// 2. the closed loop braking: the throttle that stops the ship margin meters above the ground that is under it now. It is the throttle
	// that gives the deceleration for stopping in the height that is left, from the speed that the ship has, plus the part of gravity that
	// acts along the path. The speed is taken as if it were all vertical (the height under the ship is all that radar shows), so the stop is
	// never lower than margin.
	IF NOT aborted {
		LOCAL brakeStartUT IS TIME:SECONDS.
		LOCAL brakeDone IS FALSE.
		SET nextSampleUT TO 0.
		// the height that the braking stops at. With more thrust than weight at zero throttle there is no descending under power: the
		// braking goes close to the ground and the engine is shut down there
		LOCAL brakeAim IS margin.
		IF touchdown AND landBurnLowestThrust() * landBurnFullAccel() > 0.95 * surfaceGravity {
			SET poweredDescent TO FALSE.
			SET brakeEndSpeed TO MIN(brakeEndSpeed, 1).
			SET brakeAim TO MIN(margin, 2).
			landBurnNote(logModel, "minimum throttle", "the least thrust, " + ROUND(100 * landBurnLowestThrust(), 1) + "% of full, is more than the weight: no powered descent, braking to " + brakeAim + " m").
		}
		UNTIL brakeDone {
			landBurnNoRailsWarp(logModel).
			landBurnThrustCheck(logModel).
			LOCAL heightNow IS heightAboveGround().
			LOCAL speedNow IS VELOCITY:SURFACE:MAG.
			LOCAL downSpeed IS MAX(0, -VERTICALSPEED).
			LOCAL gravityNow IS SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2.
			LOCAL accelMax IS 0.
			IF SHIP:MASS > 0 SET accelMax TO landBurnFullAccel().
			// the height that is left to stop in, kept 2% short
			LOCAL room IS 0.98 * (heightNow - brakeAim).
			LOCAL pathGravity IS 0.
			IF speedNow > 0.1 SET pathGravity TO gravityNow * downSpeed / speedNow.
			LOCAL decelNeeded IS 1E6.
			IF room > 0.1 SET decelNeeded TO speedNow^2 / (2 * room).
			LOCAL accelNeeded IS decelNeeded + pathGravity.
			LOCAL throttleCommand IS 1.
			IF accelMax > 0 SET throttleCommand TO MIN(1, MAX(0, accelNeeded / accelMax)).
			// with drag the braking keeps running ahead of what it asks for, and would crawl down from high up
			IF SHIP:BODY:ATM:EXISTS AND accelMax > 0 SET throttleCommand TO throttleCommand * landBurnFade(brakeAim, accelMax).
			SET globalThrottle TO landBurnThrottleFor(throttleCommand).
			LOCAL cutThrottle IS landBurnShutdown(engineCut, brakeAim).
			IF cutThrottle >= 0 SET globalThrottle TO cutThrottle.
			IF GROUNDSPEED < 0.1 SET globalSteer TO SHIP:UP:VECTOR.
			// at low speed retrograde swings too fast to learn from, so the lead stays as it is
			ELSE SET globalSteer TO landBurnLeadSteering(steerLead, speedNow > 10).
			IF NOT engineCut["off"] AND TIME:SECONDS >= engineCut["quietUT"] landBurnStaging(stagingState).
			LOCAL brakeText IS "CLOSED LOOP BRAKING".
			IF engineCut["off"] SET brakeText TO "ENGINE OFF, to light again".
			landBurnPanel(panel, brakeText, "Braking needs " + screenNumber(accelNeeded, 2, 6) + " of " + screenNumber(accelMax, 2, 6) + " m/s2").
			IF TIME:SECONDS >= nextSampleUT {
				landBurnSample(logModel, "brake", burnStartUT, accelNeeded, accelMax).
				SET nextSampleUT TO TIME:SECONDS + sampleEvery.
			}
			// within 2 m of the ground there is no descent to take over (its loop ends there) and the drop would add to the speed, so the
			// braking goes on to 1 m/s
			LOCAL endSpeed IS brakeEndSpeed.
			IF heightNow < 2 SET endSpeed TO MIN(endSpeed, 1).
			IF (speedNow < endSpeed OR VERTICALSPEED > 0) AND NOT engineCut["off"] SET brakeDone TO TRUE.
			IF abortKeyPressed() {
				SET brakeDone TO TRUE.
				SET endNow TO TRUE.
				landBurnNote(logModel, "abort", "the abort key during the braking").
			}
			WAIT 0.
		}
		// an abort must not leave the ship with its engines shut down
		IF engineCut["stopped"] landBurnEnginesActive(engineCut, TRUE).
		IF engineCut["rcs"] {
			SET SHIP:CONTROL:FORE TO 0.
			RCS OFF.
			SET engineCut["rcs"] TO FALSE.
		}
		landBurnNote(logModel, "brake end", ROUND(TIME:SECONDS - brakeStartUT, 2) + " s of braking, height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s, vertical speed " + ROUND(VERTICALSPEED, 2) + " m/s").
		SET record["Brake Stop UT"] TO TIME:SECONDS.
		SET record["Brake Stop Height"] TO heightAboveGround().
		SET record["Brake Stop Surface Speed"] TO VELOCITY:SURFACE:MAG.
		SET record["Brake Stop Vertical Speed"] TO VERTICALSPEED.
		SET record["Actual Terrain Under Ship"] TO SHIP:GEOPOSITION:TERRAINHEIGHT.
		SET record["Latitude"] TO SHIP:LATITUDE.
		SET record["Longitude"] TO SHIP:LONGITUDE.
		landBurnSample(logModel, "brake end", burnStartUT).
	}

	// 3. the descent to the ground, the same as modes 4 and 5 of KerbalLandVac.ks: a vertical speed that depends on the height, held by a
	// PID, and then the drop of the last meters with the throttle off. The ship stands nearly upright, leaning against what is left of the
	// horizontal speed (landBurnUprightSteering).
	IF NOT aborted AND touchdown AND NOT endNow {
		LOCAL descentPID IS PIDLOOP(0.5, 0.1, 0, 0, 1).
		GEAR ON.
		LIGHTS ON.
		SET nextSampleUT TO 0.
		IF poweredDescent {
			LOCAL descentStartUT IS TIME:SECONDS.
			// the braking hands over faster than the descent flies, and a PID that started on the descent speed would ask for full throttle
			// for a moment. So the speed that it holds is eased from the speed at the handover, over 3 s or faster when there is not the
			// height for that, and its output is added to the throttle that the ship is expected to need (hover, plus the easing)
			LOCAL entrySpeed IS VERTICALSPEED.
			LOCAL slowestSpeed IS -2 * descentScale.
			LOCAL easeRate IS 0.
			IF entrySpeed < slowestSpeed SET easeRate TO MAX((slowestSpeed - entrySpeed) / 3, (entrySpeed^2 - slowestSpeed^2) / (2 * MAX(0.5, heightAboveGround() - 1))).
			// ended 0.5 m up, for the drop with the throttle off to add little speed. A leg can touch first on a slope, so also on landing
			UNTIL heightAboveGround() < 0.5 OR SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED" OR abortKeyPressed() {
				landBurnNoRailsWarp(logModel).
				landBurnThrustCheck(logModel).
				LOCAL heightNow IS heightAboveGround().
				LOCAL targetSpeed IS descentScale * MIN(-2, MIN(-heightNow / 25.0, (25 - heightNow) / 12.5)).
				LOCAL easeSpeed IS entrySpeed + easeRate * (TIME:SECONDS - descentStartUT).
				// the acceleration of the engines at full throttle, and the share of it that is expected to be needed
				LOCAL fullAccel IS MAX(0.001, SHIP:AVAILABLETHRUST / SHIP:MASS).
				LOCAL baseThrottle IS surfaceGravity / fullAccel.
				IF easeRate > 0 AND easeSpeed < targetSpeed {
					SET targetSpeed TO easeSpeed.
					SET baseThrottle TO baseThrottle + easeRate / fullAccel.
				}
				SET baseThrottle TO MIN(1, baseThrottle).
				SET descentPID:SETPOINT TO targetSpeed.
				LOCAL lowest IS landBurnLowestThrust().
				SET descentPID:MINOUTPUT TO lowest - baseThrottle.
				SET descentPID:MAXOUTPUT TO 1 - baseThrottle.
				SET globalThrottle TO landBurnThrottleFor(baseThrottle + descentPID:UPDATE(TIME:SECONDS, VERTICALSPEED)).
				SET globalSteer TO landBurnUprightSteering(surfaceGravity).
				landBurnStaging(stagingState).
				landBurnPanel(panel, "DESCENT TO THE GROUND", "Vertical speed setpoint " + screenNumber(descentPID:SETPOINT, 2, 7) + " m/s").
				IF TIME:SECONDS >= nextSampleUT {
					landBurnSample(logModel, "descent", burnStartUT).
					SET nextSampleUT TO TIME:SECONDS + sampleEvery.
				}
				WAIT 0.
			}
			landBurnNote(logModel, "descent end", ROUND(TIME:SECONDS - descentStartUT, 2) + " s of descent, height " + ROUND(heightAboveGround(), 1) + " m, vertical speed " + ROUND(VERTICALSPEED, 2) + " m/s").
		}
		// the drop: throttle off, RCS for the attitude, until the ship is down and still, or has been down long enough without stopping:
		// on a steep slope it can creep downhill for as long as it is watched
		SET globalThrottle TO 0.
		RCS ON.
		LOCAL dropStartUT IS TIME:SECONDS.
		// the longest the drop is waited for: a fall in low gravity takes a long time
		LOCAL dropLimit IS 60 + 4 * SQRT(2 * MAX(0, heightAboveGround()) / surfaceGravity).
		// when the ship last came to be on the ground or water (0 while it is not, as in a bounce), and how long it is then waited for
		LOCAL landedSince IS 0.
		LOCAL slideLimit IS 10.
		// with no powered descent the ship stands square to the ground, for all of the legs to touch: it leans toward downhill by the slope,
		// which is the direction of the normal of the ground, 15 degrees at most
		LOCAL leanHeading IS 0.
		LOCAL leanAngle IS 0.
		IF NOT poweredDescent {
			LOCAL groundSlope IS landBurnSlope().
			SET leanHeading TO groundSlope["downhill"].
			SET leanAngle TO MIN(15, groundSlope["slope"]).
			landBurnNote(logModel, "drop", "no powered descent: height " + ROUND(heightAboveGround(), 1) + " m, ground slope " + ROUND(groundSlope["slope"], 1) + " deg, leaning " + ROUND(leanAngle, 1) + " deg toward " + ROUND(leanHeading)).
		}
		UNTIL (TIME:SECONDS > dropStartUT + 5 AND VELOCITY:SURFACE:MAG < 0.5 AND (SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED")) OR (landedSince > 0 AND TIME:SECONDS > landedSince + slideLimit) OR TIME:SECONDS > dropStartUT + dropLimit OR abortKeyPressed() {
			IF SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED" {
				IF landedSince = 0 SET landedSince TO TIME:SECONDS.
			} ELSE SET landedSince TO 0.
			SET globalThrottle TO 0.
			IF poweredDescent SET globalSteer TO landBurnUprightSteering(surfaceGravity).
			ELSE SET globalSteer TO HEADING(leanHeading, 90 - leanAngle).
			landBurnPanel(panel, "DROP, THROTTLE OFF", "Waiting for the ship to be still").
			IF TIME:SECONDS >= nextSampleUT {
				landBurnSample(logModel, "drop", burnStartUT).
				SET nextSampleUT TO TIME:SECONDS + sampleEvery.
			}
			WAIT 0.
		}
		SET record["Touchdown UT"] TO TIME:SECONDS.
		SET record["Touchdown Surface Speed"] TO VELOCITY:SURFACE:MAG.
		SET record["Touchdown Latitude"] TO SHIP:LATITUDE.
		SET record["Touchdown Longitude"] TO SHIP:LONGITUDE.
		SET record["Touchdown Status"] TO SHIP:STATUS.
		LOCAL slideText IS "".
		IF VELOCITY:SURFACE:MAG >= 0.5 AND (SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED") SET slideText TO ", still sliding on a slope of " + ROUND(landBurnSlope()["slope"], 1) + " deg".
		landBurnNote(logModel, "touchdown", ROUND(TIME:SECONDS - dropStartUT, 2) + " s of drop, status " + SHIP:STATUS + ", surface speed " + ROUND(VELOCITY:SURFACE:MAG, 3) + " m/s" + slideText).
		landBurnSample(logModel, "touchdown", burnStartUT).
	}

	SET globalThrottle TO 0.
	setLockedThrottle(FALSE).
	setLockedSteering(FALSE).
	SET KUNIVERSE:TIMEWARP:WARP TO 0.
	// back to the usual mode, when there is no warp left to be slowing down
	IF KUNIVERSE:TIMEWARP:RATE <= 1 SET KUNIVERSE:TIMEWARP:MODE TO "RAILS".
	IF aborted {
		SET loopMessage TO "Burn aborted before ignition: " + burnInfo["reason"].
		landBurnNote(logModel, "end", "no burn: " + burnInfo["reason"]).
	} ELSE {
		SET record["Mass At End"] TO SHIP:MASS * 1000.
		SET record["Max Steering Error"] TO maxSteerError.
		SET record["Physics Warp Level"] TO physicsWarpUsed.
		landBurnLogRecord(logModel, logModel["resultPath"], record).
		IF record["Touchdown Status"] <> "" SET loopMessage TO "Landed: " + SHIP:STATUS + ", " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s".
		ELSE SET loopMessage TO "Stopped " + distanceToString(heightAboveGround()) + " above ground".
		// a ship that lost its thrust on the way down has not landed as it was meant to, whatever its status says now
		IF logModel:HASKEY("dryHeight") SET loopMessage TO "NO THRUST from " + ROUND(logModel["dryHeight"]) + " m up; " + loopMessage.
		landBurnNote(logModel, "end", loopMessage).
	}
	landBurnFlush(logModel).
	IF landBurnUnsent(logModel) > 0 SET loopMessage TO loopMessage + "; " + landBurnUnsent(logModel) + " log rows not sent (no connection)".
}

// Finds the Universal Time that the ship's path first reaches the ground (the terrain under it, looked up where the body will have rotated
// to by then). The path is walked forward from now until it is at or below the ground, and the last step is halved. A step is half of
// the time that the ship would take over its height at its speed, at least 10 s and at most 120 s, so a long fall takes few steps.
// It stops looking when the orbit comes round again, at the end of the sphere of influence or after a day.
// Passed the following
//			model (lexicon, from landBurnModel: "body" and "spinVector")
// Returns a UT in seconds, or -1 when the path does not reach the ground in that time (it is rising, or its periapsis is above the ground)
FUNCTION findImpactUT {
	PARAMETER model.

	LOCAL groundBody IS model["body"].
	LOCAL spinVector IS model["spinVector"].
	LOCAL nowUT IS TIME:SECONDS.
	LOCAL horizonUT IS nowUT + 86400.
	IF SHIP:ORBIT:ECCENTRICITY < 1 SET horizonUT TO MIN(horizonUT, nowUT + SHIP:ORBIT:PERIOD).
	IF SHIP:ORBIT:HASNEXTPATCH SET horizonUT TO MIN(horizonUT, nowUT + SHIP:ORBIT:NEXTPATCHETA - 1).

	// the speed of the ship where centerHeightAt last looked
	LOCAL pathSpeed IS 0.
	// how high the center of the ship is above the ground at a UT
	LOCAL FUNCTION centerHeightAt {
		PARAMETER atUT.
		LOCAL pathState IS landBurnStateAt(model, atUT).
		LOCAL pathPosition IS pathState[0].
		SET pathSpeed TO pathState[1]:MAG.
		LOCAL lookupPosition IS pathPosition.
		IF spinVector:MAG > 0 SET lookupPosition TO ANGLEAXIS(-spinVector:MAG * (atUT - nowUT) * CONSTANT:RADTODEG, spinVector:NORMALIZED) * pathPosition.
		RETURN pathPosition:MAG - groundBody:RADIUS - MAX(0, groundBody:GEOPOSITIONOF(lookupPosition + groundBody:POSITION):TERRAINHEIGHT).
	}

	LOCAL aboveUT IS nowUT + 1.
	LOCAL aboveHeight IS centerHeightAt(aboveUT).
	IF aboveHeight <= 0 RETURN aboveUT.
	LOCAL belowUT IS -1.
	UNTIL aboveUT >= horizonUT OR belowUT > 0 {
		LOCAL nextUT IS MIN(horizonUT, aboveUT + MIN(120, MAX(10, aboveHeight / (2 * MAX(1, pathSpeed))))).
		LOCAL nextHeight IS centerHeightAt(nextUT).
		IF nextHeight <= 0 SET belowUT TO nextUT.
		ELSE {
			SET aboveUT TO nextUT.
			SET aboveHeight TO nextHeight.
		}
	}
	IF belowUT < 0 RETURN -1.
	FROM {LOCAL halving IS 0.} UNTIL halving >= 12 STEP {SET halving TO halving + 1.} DO {
		LOCAL middleUT IS (aboveUT + belowUT) / 2.
		IF centerHeightAt(middleUT) <= 0 SET belowUT TO middleUT.
		ELSE SET aboveUT TO middleUT.
	}
	RETURN belowUT.
}

// The direction to steer in order to thrust against the surface velocity. The steering trails a direction that keeps turning, as
// retrograde does all through the burn, and the simulation has the thrust exactly on retrograde. So what the ship points away from
// retrograde is added up, and the steering is aimed that much ahead until the difference is gone. It takes about 5 s to follow a
// change, is left alone while the ship is more than 5 degrees off (it is still turning there) and is at most 3 degrees.
// Passed the following
//			lead (lexicon: "correction", vector, what has been added up, and "UT", of the last call)
//			learn (boolean, FALSE to use the correction as it is)
// Returns a vector
FUNCTION landBurnLeadSteering {
	PARAMETER lead.
	PARAMETER learn IS TRUE.

	LOCAL wanted IS -VELOCITY:SURFACE:NORMALIZED.
	LOCAL facingNow IS SHIP:FACING:FOREVECTOR.
	LOCAL stepTime IS MIN(0.5, TIME:SECONDS - lead["UT"]).
	SET lead["UT"] TO TIME:SECONDS.
	IF learn AND VANG(facingNow, wanted) < 5 SET lead["correction"] TO lead["correction"] + (wanted - facingNow) * (0.2 * stepTime).
	SET lead["correction"] TO VXCL(wanted, lead["correction"]).
	IF lead["correction"]:MAG > 0.05 SET lead["correction"] TO lead["correction"]:NORMALIZED * 0.05.
	RETURN wanted + lead["correction"].
}

// The rotation of the body as a vector (rad/s, with the sign that VCRS(spinVector, position) is the velocity of the ground at the
// position, in the frame of the positions). The sign is taken from the measured difference between the orbital and the surface velocity.
FUNCTION landBurnSpinVector {
	LOCAL bodyPosition IS SHIP:POSITION - SHIP:BODY:POSITION.
	LOCAL surfaceMotion IS SHIP:VELOCITY:ORBIT - SHIP:VELOCITY:SURFACE.
	LOCAL spinUnit IS SHIP:BODY:ANGULARVEL:NORMALIZED.
	IF VDOT(VCRS(spinUnit, bodyPosition), surfaceMotion) < 0 SET spinUnit TO -spinUnit.
	RETURN spinUnit * (2 * CONSTANT:PI / SHIP:BODY:ROTATIONPERIOD).
}

// The highest stage number that must not be fired: the one that would drop a landing leg or a wheel, or this processor (-1 when no
// staging would).
FUNCTION landBurnKeepStage {
	LOCAL keepStage IS partDropStage(CORE:PART).
	FOR onePart IN SHIP:PARTS {
		IF onePart:HASMODULE("ModuleLandingLeg") OR onePart:HASMODULE("ModuleWheelBase") OR onePart:HASMODULE("ModuleWheelDeployment") SET keepStage TO MAX(keepStage, partDropStage(onePart)).
	}
	RETURN keepStage.
}

// Whether there is a staging between two stages of a stage list: a time without thrust, or mass that is dropped.
FUNCTION landBurnIsStaging {
	PARAMETER previous.
	PARAMETER following.
	RETURN following["gap"] > 0 OR previous["wetMass"] - previous["propellant"] - following["wetMass"] > 1.
}

// The times of the stagings in the simulated burn, in seconds from the ignition. The burn is at full throttle, so each stage lasts
// its propellant over its flow.
// Passed the following
//			model (lexicon, from landBurnModel: "stages" and "startDelay")
// Returns a list of scalars
FUNCTION landBurnStagingTimes {
	PARAMETER model.
	LOCAL stageList IS model["stages"].
	LOCAL times IS LIST().
	LOCAL elapsed IS model["startDelay"].
	FROM {LOCAL index IS 1.} UNTIL index >= stageList:LENGTH STEP {SET index TO index + 1.} DO {
		SET elapsed TO elapsed + stageList[index - 1]["propellant"] / stageList[index - 1]["flowRate"].
		IF landBurnIsStaging(stageList[index - 1], stageList[index]) times:ADD(elapsed).
		SET elapsed TO elapsed + stageList[index]["gap"].
	}
	RETURN times.
}

// Stages when stageIfNeeded's rules ask for it and it is allowed (see landBurnKeepStage). It only fires the stage and does not wait, so
// that the loop that calls it goes on steering; the next staging is held off for a second. After a staging shipInfo is rebuilt, which
// also refreshes the bounds that heightAboveGround measures from.
// Passed the following
//			stagingState (lexicon: "keepStage", "thrustSeen" (an engine has given thrust), "refresh" (shipInfo is out of date), "nextUT"
//			and "resourcesUT" (UT of the next check and of the next reading of the tanks), "waiting" (a staging is due and waits for the
//			time warp to end), "quietUT" (no time warp before this, just after a staging), "model", "panel" and "startUT")
FUNCTION landBurnStaging {
	PARAMETER stagingState.

	LOCAL panel IS stagingState["panel"].
	IF stagingState["refresh"] {
		updateShipInfo().
		SET stagingState["refresh"] TO FALSE.
		// the engines and propellant that the terminal shows
		LOCAL engineStat IS shipInfo["CurrentStage"].
		IF engineStat["mDot"] > 0 SET panel["exhaustSpeed"] TO engineStat["Thrust"] / engineStat["mDot"].
		SET panel["propellant"] TO MAX(0, landBurnAccessiblePropellant(engineStat["Engines"])).
		SET panel["massAtStart"] TO SHIP:MASS * 1000.
	}
	IF TIME:SECONDS < stagingState["nextUT"] RETURN.
	SET stagingState["nextUT"] TO TIME:SECONDS + 0.2.
	IF NOT stagingState["thrustSeen"] AND landBurnEngineThrust()[0] > 0 SET stagingState["thrustSeen"] TO TRUE.
	IF STAGE:NUMBER - 1 <= stagingState["keepStage"] OR STAGE:NUMBER = 0 OR NOT STAGE:READY RETURN.
	IF TIME:SECONDS >= stagingState["resourcesUT"] {
		updateShipInfoResources().
		SET stagingState["resourcesUT"] TO TIME:SECONDS + 1.
	}
	LOCAL reason IS stageIfNeeded(stagingState["thrustSeen"], FALSE).
	SET stagingState["waiting"] TO reason <> "None".
	IF reason = "None" RETURN.
	// not in time warp: it stages on a later pass
	IF KUNIVERSE:TIMEWARP:RATE > 1 {
		SET KUNIVERSE:TIMEWARP:WARP TO 0.
		RETURN.
	}
	landBurnNote(stagingState["model"], "staging", "firing stage " + (STAGE:NUMBER - 1) + " (" + reason + "), " + ROUND(TIME:SECONDS - stagingState["startUT"], 2) + " s into the burn, height " +
		ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s").
	STAGE.
	SET stagingState["waiting"] TO FALSE.
	SET stagingState["quietUT"] TO TIME:SECONDS + 2.
	SET stagingState["refresh"] TO TRUE.
	SET stagingState["nextUT"] TO TIME:SECONDS + 1.
}

// The propellant (kg) that a list of engines can burn: each engine reports how much of each of its propellants it can reach (through
// crossfeed too), and the engines use them in fixed proportions, so the scarcest propellant, in terms of the mass flow, sets how much
// of the mix there is. Flamed out engines do not count.
// Passed the following
//			engineList (list of engines)
// Returns a scalar, kg, or -1 when the engines give no mass flow
FUNCTION landBurnAccessiblePropellant {
	PARAMETER engineList.

	LOCAL mixFlow IS LEXICON().
	LOCAL poolMass IS LEXICON().
	LOCAL totalFlow IS 0.
	FOR oneEngine IN engineList {
		IF NOT isSpentEngine(oneEngine) AND oneEngine:MAXMASSFLOW > 0 {
			LOCAL ratioSum IS 0.
			FOR fuelName IN oneEngine:CONSUMEDRESOURCES:KEYS {
				SET ratioSum TO ratioSum + oneEngine:CONSUMEDRESOURCES[fuelName]:RATIO * resourceDensity(correctFuelName(fuelName)).
			}
			IF ratioSum > 0 {
				SET totalFlow TO totalFlow + oneEngine:MAXMASSFLOW.
				FOR fuelName IN oneEngine:CONSUMEDRESOURCES:KEYS {
					LOCAL consumed IS oneEngine:CONSUMEDRESOURCES[fuelName].
					LOCAL density IS resourceDensity(correctFuelName(fuelName)).
					IF NOT mixFlow:HASKEY(fuelName) {
						mixFlow:ADD(fuelName, 0).
						poolMass:ADD(fuelName, 0).
					}
					SET mixFlow[fuelName] TO mixFlow[fuelName] + oneEngine:MAXMASSFLOW * consumed:RATIO * density / ratioSum.
					// the engines reach the same tanks, so what they can reach is counted once
					SET poolMass[fuelName] TO MAX(poolMass[fuelName], consumed:AMOUNT * density).
				}
			}
		}
	}
	IF totalFlow <= 0 RETURN -1.
	LOCAL propellant IS -1.
	FOR fuelName IN mixFlow:KEYS {
		IF mixFlow[fuelName] > 0 {
			LOCAL possible IS poolMass[fuelName] * totalFlow / mixFlow[fuelName].
			IF propellant < 0 OR possible < propellant SET propellant TO possible.
		}
	}
	RETURN propellant.
}

// Builds the landing burn model for simulateTrajectory. The one parameter of the model is the UT of the ignition.
// Passed the following
//			marginDistance (scalar, m, height of the bottom of the ship above the ground where the burn should stop)
// Returns a model lexicon (see simulateTrajectory in librarySolvers.ks)
FUNCTION landBurnModel {
	PARAMETER marginDistance.
	PARAMETER dragArea IS 0.

	// with no staging: the engines of the current stage, the mass of the ship as it is, and all of the propellant that those
	// engines can draw (they draw from tanks of other stages by crossfeed, which the shipInfo stage list does not count)
	LOCAL stageList IS burnStageList(LIST(shipInfo["CurrentStage"]), 0, 0).
	LOCAL reachablePropellant IS landBurnAccessiblePropellant(shipInfo["CurrentStage"]["Engines"]).
	SET stageList[0]["wetMass"] TO SHIP:MASS * 1000.
	IF reachablePropellant > 0 SET stageList[0]["propellant"] TO MIN(reachablePropellant, stageList[0]["wetMass"] * 0.95).
	// the time from the ignition command to the first thrust and the spool times, from the vehicle model as in Exec.ks, and the time
	// that the game takes to start the thrust after the throttle is set (0.04 to 0.06 s on the last flights logged, which the model does not have)
	LOCAL keepStage IS landBurnKeepStage().
	LOCAL vehiclePlan IS vehicleBurnPlan(LEXICON(), keepStage).
	LOCAL startDelay IS 0.
	LOCAL spoolUp IS 0.
	LOCAL spoolDown IS 0.
	IF vehiclePlan["Error"] = "None" {
		SET startDelay TO MAX(vehiclePlan["StartDelay"], 0).
		SET spoolUp TO vehiclePlan["Options"]["spoolUp"].
		SET spoolDown TO vehiclePlan["Options"]["spoolDown"].
	}
	// the vehicle model's stage list instead, when something is staged or dropped during it
	LOCAL staged IS FALSE.
	IF vehiclePlan["Error"] = "None" {
		LOCAL planStages IS vehiclePlan["Stages"].
		FROM {LOCAL planIndex IS 1.} UNTIL planIndex >= planStages:LENGTH STEP {SET planIndex TO planIndex + 1.} DO {
			IF landBurnIsStaging(planStages[planIndex - 1], planStages[planIndex]) SET staged TO TRUE.
		}
		IF staged SET stageList TO planStages.
	}
	// how far the center of mass is above the bottom of the ship (the simulation follows the center of mass)
	LOCAL centerHeight IS SHIP:ALTITUDE - MAX(0, SHIP:GEOPOSITION:TERRAINHEIGHT).
	LOCAL centerOffset IS MAX(0, centerHeight - heightAboveGround()).
	LOCAL model IS LEXICON(
		"mu", SHIP:BODY:MU,
		"body", SHIP:BODY,
		"stages", stageList,
		"keepStage", keepStage,
		"staged", staged,
		"step", 2,
		"planThrottle", 1,
		"spoolUp", spoolUp,
		"spoolDown", spoolDown,
		"startDelay", startDelay + 0.05,
		"initial", landBurnInitial@,
		"control", landBurnControl@,
		"residual", landBurnResidual@,
		"event", landBurnEvent@,
		"abort", landBurnAbortCheck@,
		"spinVector", landBurnSpinVector(),
		"earliest", TIME:SECONDS + 12,
		"evaluations", 0,
		"phase", "seek",
		"runStart", TIME:SECONDS,
		"resultPath", "0:Logs/RK4Result.csv",
		"flightPath", "0:Logs/RK4Flight.csv",
		"predictedPath", "0:Logs/RK4Predicted.csv",
		"eventsPath", "0:Logs/RK4Events.csv",
		"stepsPath", "0:Logs/RK4Steps.csv",
		"buffers", landBurnLogBuffers(),
		"headers", landBurnLogHeaders(),
		"margin", marginDistance,
		"centerOffset", centerOffset,
		"terrainAlong", 300,
		"terrainAcross", 75,
		"stopSpeed", 0.5).
	IF SHIP:BODY:ATM:EXISTS {
		// the vehicle model's stage list has vacuum thrust, the other one the thrust at the pressure here
		LOCAL referencePressure IS 0.
		IF NOT staged SET referencePressure TO SHIP:BODY:ATM:ALTITUDEPRESSURE(SHIP:ALTITUDE).
		landBurnAddAir(model, referencePressure, dragArea).
	}
	RETURN model.
}

// Adds the atmosphere to a model: the drag (see libraryFlightSim.ks), the thrust at the air pressure, the throttle that the burn is
// planned at, and the flight until the ignition with the drag ("coast"). The size of the drag is a share of the estimate from the size
// of the ship, low on purpose (see above).
// Passed the following
//			model (lexicon, see landBurnModel)
//			referencePressure (scalar, atmospheres, the pressure that the thrust of the model's stages is at)
FUNCTION landBurnAddAir {
	PARAMETER model.
	PARAMETER referencePressure.
	// the size of the drag as measured in flight (m^2), 0 for the estimate
	PARAMETER dragArea IS 0.

	LOCAL litList IS LIST().
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	FOR oneEngine IN engineList {
		IF oneEngine:IGNITION AND NOT oneEngine:FLAMEOUT litList:ADD(oneEngine).
	}
	LOCAL thrustTable IS thrustTableBuild(litList, SHIP:BODY:ATM:ALTITUDEPRESSURE(0)).
	LOCAL referenceThrust IS thrustTableValue(thrustTable, referencePressure).
	IF referenceThrust <= 0 SET thrustTable TO LIST().
	// a low estimate from the ship's box, or 80% of what was measured (a measurement 15% high still lands). A ship that drops parts has less drag after that, by an amount
	// that cannot be measured beforehand, so from the first staging on the estimate is used again (when it is the lower)
	LOCAL estimate IS 0.25 * dragScaleFromSize().
	LOCAL planArea IS estimate.
	IF dragArea > 0 SET planArea TO 0.8 * dragArea.
	model:ADD("dragEnv", dragEnvironmentBuild(SHIP:BODY, planArea)).
	model:ADD("dragAfterStaging", MIN(1, estimate / planArea)).
	model:ADD("dragNow", 1).
	SET model["planThrottle"] TO landBurnPlanThrottle.
	model:ADD("thrustTable", thrustTable).
	model:ADD("thrustReference", referenceThrust).
	model:ADD("atmosphereHeight", SHIP:BODY:ATM:HEIGHT).
	model:ADD("air", landBurnAir@).
	IF thrustTable:LENGTH > 0 model:ADD("thrustFactor", landBurnThrustFactor@).
	landBurnCoast(model).
}

// The acceleration that the engines of the current stage give at full throttle (m/s^2), whether they are burning or not
FUNCTION landBurnFullAccel {
	LOCAL total IS 0.
	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] SET total TO total + oneEngine:POSSIBLETHRUST.
	RETURN total / SHIP:MASS.
}

// The share of full thrust that stops the ship in a height (m), with no help from drag, and with the speed taken as if it were all
// vertical. Passed the height and the acceleration at full throttle (m/s^2).
FUNCTION landBurnStopShare {
	PARAMETER room.
	PARAMETER accelMax.

	LOCAL speedNow IS VELOCITY:SURFACE:MAG.
	IF speedNow <= 0.1 RETURN 0.
	IF room <= 0.1 RETURN 1E6.
	LOCAL needed IS speedNow^2 / (2 * 0.98 * room) + SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2 * MAX(0, -VERTICALSPEED) / speedNow.
	RETURN needed / MAX(0.001, accelMax).
}

// How much of the planned throttle to keep, 0 to 1, when the ship is set to stop well above the margin: see landBurnFadeLow. The stop
// is reckoned with no drag, so that the thrust coming back in time does not depend on it, and with the speed taken as if it were all
// vertical. Passed the margin (m) and the acceleration at full throttle (m/s^2).
FUNCTION landBurnFade {
	PARAMETER marginDistance.
	PARAMETER accelMax.

	LOCAL aboveMargin IS heightAboveGround() - marginDistance.
	IF aboveMargin < landBurnFadeFloor RETURN 1.
	LOCAL speedNow IS VELOCITY:SURFACE:MAG.
	IF speedNow <= 0.1 RETURN 0.
	LOCAL needed IS speedNow^2 / (2 * 0.98 * aboveMargin).
	// what the planned throttle slows the ship by: its thrust less the part of gravity along the path
	LOCAL gives IS landBurnPlanThrottle * accelMax - SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2 * MAX(0, -VERTICALSPEED) / speedNow.
	IF gives <= 0.1 RETURN 1.
	RETURN MIN(1, MAX(0, (needed / gives - landBurnFadeLow) / (landBurnFadeHigh - landBurnFadeLow))).
}

// Whether every engine of the current stage can be lit again: it allows a restart and has an ignition left
FUNCTION landBurnCanRelight {
	IF shipInfo["CurrentStage"]["Engines"]:LENGTH = 0 RETURN FALSE.
	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] {
		IF NOT oneEngine:ALLOWRESTART OR oneEngine:IGNITIONS = 0 RETURN FALSE.
	}
	RETURN TRUE.
}

// How much of the current mass the engines of the current stage burn in a second at full throttle
FUNCTION landBurnFlowShare {
	LOCAL total IS 0.
	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] SET total TO total + oneEngine:POSSIBLETHRUST / (MAX(1, oneEngine:VISP) * 9.80665).
	RETURN total / SHIP:MASS.
}

// The height (m) that the ship goes down while it is stopped from its present speed, with drag, holding a share of full thrust from now
// on. The path is taken to keep its present slope. The drag is that of the area that was measured in flight, 10% short. Returns 1E9
// when the ship would not slow down. Passed the state of landBurnShutdown, the share of full thrust, the acceleration at full throttle
// (m/s^2) and the share of the mass that full throttle burns in a second.
FUNCTION landBurnStopDistance {
	PARAMETER state.
	PARAMETER thrustShare.
	PARAMETER accelMax.
	PARAMETER flowShare.

	LOCAL environment IS state["model"]["dragEnv"].
	LOCAL areaFactor IS 0.9 * state["area"] / environment["Scale"].
	LOCAL speedLeft IS VELOCITY:SURFACE:MAG.
	LOCAL slope IS MAX(0.2, -VERTICALSPEED / MAX(0.1, speedLeft)).
	LOCAL gravityAlong IS SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2 * slope.
	LOCAL startAltitude IS SHIP:ALTITUDE.
	LOCAL massNow IS SHIP:MASS * 1000.
	LOCAL lost IS 0.
	LOCAL elapsed IS 0.
	LOCAL stepCount IS 0.
	UNTIL speedLeft <= 1 OR stepCount >= 100 {
		LOCAL slowdown IS thrustShare * accelMax / MAX(0.1, 1 - thrustShare * flowShare * elapsed) + areaFactor * dragForceAt(environment, startAltitude - lost, speedLeft) / massNow - gravityAlong.
		IF slowdown <= 0.05 RETURN 1E9.
		// a tenth of the time that is left at this rate, so that the steps shrink with the speed
		LOCAL interval IS MIN(speedLeft / slowdown, MAX(0.1, speedLeft / slowdown / 10)).
		LOCAL nextSpeed IS MAX(0, speedLeft - slowdown * interval).
		SET lost TO lost + (speedLeft + nextSpeed) / 2 * interval * slope.
		SET speedLeft TO nextSpeed.
		SET elapsed TO elapsed + interval.
		SET stepCount TO stepCount + 1.
	}
	RETURN lost.
}

// Shuts down or activates the engines of the current stage, and notes in the state of landBurnShutdown which it was
FUNCTION landBurnEnginesActive {
	PARAMETER state.
	PARAMETER turnOn.

	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] {
		IF turnOn oneEngine:ACTIVATE.
		ELSE oneEngine:SHUTDOWN.
	}
	SET state["stopped"] TO NOT turnOn.
}

// Engines that cannot throttle below the weight of the ship can only stop it, and when they are set to stop it high up there is no
// way down with them burning. So they are shut down, the ship falls, and they are lit again. Where to shut down and to light again is
// worked out by integrating the rest of the way (landBurnStopDistance) with the drag area that was measured in flight. It is done once:
//  - shut down when the least thrust would stop the ship in less than 70% of the height that is left
//  - light again when half way between the least and full thrust only just stops it
//  - from there on, hold the share of thrust that stops it at the height aimed at, with no plan any more
// The RCS holds the attitude while the engines are off, and pushes the propellant to them (where an ullage is asked for) before they
// are lit. Passed the state that it keeps between calls (see where it is made) and the height that the stop is aimed at (m). Returns
// the throttle to set, or -1 while it has no say.
FUNCTION landBurnShutdown {
	PARAMETER state.
	PARAMETER aimHeight.

	IF NOT state["allowed"] RETURN -1.
	// the drag area, measured once a second above 50 m/s
	LOCAL measured IS landBurnMeasureDrag(state["measure"], state["model"], 1).
	IF measured > 0 {
		SET state["area"] TO measured.
		landBurnNote(state["model"], "drag measured", ROUND(measured, 2) + " m2, speed " + ROUND(VELOCITY:SURFACE:MAG) + " m/s, height " + ROUND(heightAboveGround()) + " m, throttle " + ROUND(globalThrottle, 3)).
	}
	LOCAL now IS TIME:SECONDS.
	// the RCS goes off a second after the engines were lit again
	IF state["rcs"] AND NOT state["off"] AND now >= state["quietUT"] - 2 {
		SET SHIP:CONTROL:FORE TO 0.
		RCS OFF.
		SET state["rcs"] TO FALSE.
	}
	IF now >= state["nextUT"] {
		SET state["nextUT"] TO now + 0.3.
		LOCAL lowest IS landBurnLowestThrust().
		LOCAL accelMax IS landBurnFullAccel().
		LOCAL flowShare IS landBurnFlowShare().
		LOCAL aboveAim IS heightAboveGround() - aimHeight.
		LOCAL lightShare IS (1 + lowest) / 2.
		IF state["off"] {
			// the height that the ship falls before the thrust is back is left out of the room
			LOCAL late IS VELOCITY:SURFACE:MAG * (MAX(0.5, state["delay"]) + 0.3) * MAX(0.2, -VERTICALSPEED / MAX(0.1, VELOCITY:SURFACE:MAG)).
			LOCAL needed IS landBurnStopDistance(state, lightShare, accelMax, flowShare) + late.
			IF state["ullage"] > 0 AND needed >= 0.7 * aboveAim SET SHIP:CONTROL:FORE TO 1.
			IF needed >= aboveAim {
				IF state["stopped"] landBurnEnginesActive(state, TRUE).
				SET state["off"] TO FALSE.
				SET state["relit"] TO TRUE.
				SET state["share"] TO lightShare.
				SET state["quietUT"] TO now + 3.
				landBurnNote(state["model"], "relight", "height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s, drag area " + ROUND(state["area"], 2) + " m2").
			}
		} ELSE IF state["relit"] {
			// one step of Newton toward the share that stops at the height aimed at (3% short of it)
			LOCAL room IS 0.97 * aboveAim.
			LOCAL here IS landBurnStopDistance(state, state["share"], accelMax, flowShare).
			LOCAL above IS landBurnStopDistance(state, MIN(1.05, state["share"] + 0.05), accelMax, flowShare).
			IF aboveAim > 15 AND here < 1E8 AND above < here {
				SET state["share"] TO state["share"] + (here - room) / (here - above) * 0.05.
			} ELSE {
				SET state["share"] TO landBurnStopShare(aboveAim, accelMax).
			}
			SET state["share"] TO MIN(1, MAX(lowest, state["share"])).
		} ELSE IF aboveAim > landBurnFadeFloor AND lowest * accelMax > 0.95 * SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2 AND landBurnCanRelight() {
			IF landBurnStopDistance(state, lowest, accelMax, flowShare) < 0.7 * aboveAim {
				SET state["off"] TO TRUE.
				SET state["offUT"] TO now.
				SET state["rcs"] TO TRUE.
				RCS ON.
				landBurnNote(state["model"], "shutdown", "stopping high at the least thrust: height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s, drag area " + ROUND(state["area"], 2) + " m2").
			}
		}
	}
	// throttle zero stops an engine under RealFuels. Where it goes on at its least thrust, it is shut down
	IF state["off"] AND NOT state["stopped"] AND now >= state["offUT"] + 1 {
		IF landBurnEngineThrust()[0] > 0 landBurnEnginesActive(state, FALSE).
	}
	IF state["off"] RETURN 0.
	IF state["relit"] RETURN landBurnThrottleFor(state["share"]).
	RETURN -1.
}

// The share of full thrust that the engines of the current stage give at zero throttle: their minimum throttles, and all of those that
// cannot be throttled. The throttle runs from there (0) to full thrust (1).
FUNCTION landBurnLowestThrust {
	LOCAL total IS 0.
	LOCAL lowest IS 0.
	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] {
		LOCAL possible IS oneEngine:POSSIBLETHRUST.
		SET total TO total + possible.
		IF oneEngine:THROTTLELOCK SET lowest TO lowest + possible.
		ELSE SET lowest TO lowest + possible * oneEngine:MINTHROTTLE.
	}
	IF total <= 0 RETURN 0.
	RETURN lowest / total.
}

// The throttle that gives a share of full thrust, or as near it as the engines go. Never zero (see landBurnMinThrottle).
FUNCTION landBurnThrottleFor {
	PARAMETER thrustShare.

	LOCAL lowest IS landBurnLowestThrust().
	IF lowest >= 0.999 RETURN 1.
	RETURN MIN(1, MAX(landBurnMinThrottle, (thrustShare - lowest) / (1 - lowest))).
}

// The engines give no thrust in on-rails warp, however far the throttle is up, so it is cancelled as soon as it is seen while
// flying down. Physics warp is left as it is. Passed the model, for the log.
FUNCTION landBurnNoRailsWarp {
	PARAMETER model.

	IF KUNIVERSE:TIMEWARP:MODE = "RAILS" AND KUNIVERSE:TIMEWARP:WARP > 0 {
		SET KUNIVERSE:TIMEWARP:WARP TO 0.
		landBurnNote(model, "rails warp cancelled", "height " + ROUND(heightAboveGround(), 1) + " m, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s").
	}
}

// Retracts the solar panels, once, when the ship is in an atmosphere or within 10 km above it: the airflow breaks them, and until it
// does their drag is measured and planned with, so that the engine is lit too late when they are gone. Returns TRUE when it retracts
// them now. Passed a lexicon with "done".
FUNCTION landBurnStowPanels {
	PARAMETER stow.

	IF stow["done"] OR NOT SHIP:BODY:ATM:EXISTS RETURN FALSE.
	IF SHIP:ALTITUDE > SHIP:BODY:ATM:HEIGHT + 10000 RETURN FALSE.
	PANELS OFF.
	SET stow["done"] TO TRUE.
	RETURN TRUE.
}

// Says on the screen and in the log when a solve's burn takes all of the propellant, so that there is nothing left for its errors, or
// not enough. Passed the result of the solve.
FUNCTION landBurnFuelWarning {
	PARAMETER info.

	LOCAL model IS info["model"].
	LOCAL burnSeconds IS 0.
	FOR oneStage IN model["stages"] IF oneStage["flowRate"] > 0 SET burnSeconds TO burnSeconds + oneStage["propellant"] / oneStage["flowRate"].
	// the burn is planned at this share of full flow, where the engines can be throttled
	SET burnSeconds TO burnSeconds / model["planThrottle"].
	IF info["reason"]:CONTAINS("propellant") OR (burnSeconds > 0 AND info["burnTime"] >= 0.99 * burnSeconds) {
		HUDTEXT("WARNING: the planned burn takes all of the propellant", 20, 2, 24, RED, FALSE).
		landBurnNote(model, "warning", "the planned burn takes all of the propellant: burn " + ROUND(info["burnTime"], 1) + " s of " + ROUND(burnSeconds, 1) + " s there is propellant for; reason '" + info["reason"] + "'").
	}
}

// Notes it when the engines give no thrust for 3 s with the throttle up, out of rails warp: the tanks are dry, or an engine has
// failed. The model keeps the height that it began at ("dryHeight"). Passed the model, for the log.
FUNCTION landBurnThrustCheck {
	PARAMETER model.

	IF globalThrottle > 0.05 AND (KUNIVERSE:TIMEWARP:MODE <> "RAILS" OR KUNIVERSE:TIMEWARP:RATE <= 1) AND landBurnEngineThrust()[0] <= 0 {
		IF NOT model:HASKEY("noThrustUT") {
			model:ADD("noThrustUT", TIME:SECONDS).
			model:ADD("noThrustHeight", heightAboveGround()).
		}
		IF TIME:SECONDS - model["noThrustUT"] >= 3 AND NOT model:HASKEY("dryHeight") {
			model:ADD("dryHeight", model["noThrustHeight"]).
			HUDTEXT("NO THRUST: out of propellant?", 20, 2, 24, RED, FALSE).
			landBurnNote(model, "no thrust", "since " + ROUND(model["noThrustHeight"], 1) + " m up with the throttle up; surface speed now " + ROUND(VELOCITY:SURFACE:MAG, 2) + " m/s").
		}
	} ELSE IF model:HASKEY("noThrustUT") {
		model:REMOVE("noThrustUT").
		model:REMOVE("noThrustHeight").
	}
}

// Upright, leaning a little against the horizontal speed: for the slow last part of a landing, where the direction of retrograde swings
// round and a ship that follows it wobbles. The lean takes the speed out over about 2 s and is at most 5 degrees.
FUNCTION landBurnUprightSteering {
	PARAMETER gravityNow.

	LOCAL upVector IS SHIP:UP:VECTOR.
	LOCAL drift IS VXCL(upVector, VELOCITY:SURFACE).
	LOCAL correction IS drift * -0.5.
	LOCAL mostLean IS gravityNow * TAN(5).
	IF correction:MAG > mostLean SET correction TO correction:NORMALIZED * mostLean.
	RETURN upVector * gravityNow + correction.
}

// The time (s) to allow for working out the ignition again, from the time that the first solve took. It may start this late before
// the planned ignition: with more drag than planned the new one is later still, and with less the ship lights at once.
FUNCTION landBurnSolveTime {
	PARAMETER firstSeconds.
	RETURN MAX(8, 1.15 * firstSeconds + 1).
}

// Measures the drag while the ship falls with its engines off, and says when to work out the ignition again with it: once, when 5
// measurements that agree (with drag of 0.5 m/s^2 or more) have been made and there is still time for the solve. Their mean without the
// highest and the lowest goes in "area". Passed the state (a lexicon of "measure", "samples", "area" and "done"), the model, the time
// that the first solve took (s), the planned ignition (UT) and the ullage time (s). Returns TRUE when it is time; the caller then sets
// "done".
FUNCTION landBurnCoastDrag {
	PARAMETER coast.
	PARAMETER model.
	PARAMETER firstSeconds.
	PARAMETER ignitionUT.
	PARAMETER ullageSeconds.

	IF coast["done"] RETURN FALSE.
	// once it is time it stays so: it is asked from inside the warp first, and the warp takes a moment to come down
	IF coast["ready"] RETURN TRUE.
	// too late for another solve: the first plan stays
	IF ignitionUT - TIME:SECONDS < landBurnSolveTime(firstSeconds) + ullageSeconds {
		SET coast["done"] TO TRUE.
		landBurnNote(model, "new plan", "no time for one, " + coast["samples"]:LENGTH + " drag measurements by then").
		RETURN FALSE.
	}
	LOCAL samples IS coast["samples"].
	LOCAL measured IS landBurnMeasureDrag(coast["measure"], model, 1).
	IF measured > 0 AND SHIP:MASS > 0 {
		LOCAL dragAccel IS measured / model["dragEnv"]["Scale"] * dragForceAt(model["dragEnv"], SHIP:ALTITUDE, VELOCITY:SURFACE:MAG) / (SHIP:MASS * 1000).
		IF dragAccel >= 0.5 {
			samples:ADD(measured).
			IF samples:LENGTH > 5 samples:REMOVE(0).
			landBurnNote(model, "drag measured", ROUND(measured, 2) + " m2 in the coast, drag " + ROUND(dragAccel, 2) + " m/s2, speed " + ROUND(VELOCITY:SURFACE:MAG) + " m/s, height " + ROUND(heightAboveGround()) + " m").
		}
	}
	IF samples:LENGTH < 5 RETURN FALSE.
	LOCAL total IS 0.
	LOCAL lowest IS samples[0].
	LOCAL highest IS samples[0].
	FOR oneSample IN samples {
		SET total TO total + oneSample.
		SET lowest TO MIN(lowest, oneSample).
		SET highest TO MAX(highest, oneSample).
	}
	IF highest > 1.3 * lowest RETURN FALSE.
	SET coast["area"] TO (total - lowest - highest) / 3.
	SET coast["ready"] TO TRUE.
	RETURN TRUE.
}

// Measures the size of the drag from how fast the ship loses energy. The energy of the flight over a turning body (the Jacobi
// integral, v^2/2 - mu/r - (speed of the ground)^2/2, v the surface speed) is changed only by the drag and the thrust, so the drag is
// what is left of its rate of change after the thrust along the path. The thrust is uneven as engines start and stop, and at a
// staging, so no measurement is made from samples of the first 2 s after either (nor after the first call). Passed the state that it keeps between calls (a lexicon with
// "UT" 0 at first), the model and the time in seconds between two samples. Returns the size (m^2) when a new measurement was made
// with drag enough to be worth it, otherwise 0.
FUNCTION landBurnMeasureDrag {
	PARAMETER measure.
	PARAMETER model.
	PARAMETER interval.

	LOCAL now IS TIME:SECONDS.
	IF measure["UT"] > 0 AND now - measure["UT"] < interval RETURN 0.
	// everything is read in one physics tick: at these speeds the height of the next one is off by some tens of meters
	WAIT 0.
	SET now TO TIME:SECONDS.
	LOCAL fromCenter IS -SHIP:BODY:POSITION.
	LOCAL radiusNow IS fromCenter:MAG.
	LOCAL speedNow IS VELOCITY:SURFACE:MAG.
	LOCAL energy IS speedNow^2 / 2 - SHIP:BODY:MU / radiusNow - VCRS(model["spinVector"], fromCenter):MAG^2 / 2.
	LOCAL massNow IS SHIP:MASS * 1000.
	LOCAL thrustAccel IS 0.
	IF massNow > 0 SET thrustAccel TO landBurnEngineThrust()[0] / massNow * COS(VANG(SHIP:FACING:FOREVECTOR, -VELOCITY:SURFACE)).
	LOCAL found IS 0.
	LOCAL altitudeNow IS SHIP:ALTITUDE.
	// an ignition, a shutdown or a staging since the last sample, or the first one
	LOCAL changed IS measure["UT"] <= 0.
	IF NOT changed SET changed TO measure["stage"] <> STAGE:NUMBER OR (ABS(thrustAccel) > 0.1) <> (ABS(measure["thrustAccel"]) > 0.1).
	IF changed SET measure["settledUT"] TO now + 2.
	// the earlier of the two samples must be after things have settled
	IF NOT changed AND measure["UT"] >= measure["settledUT"] AND now - measure["UT"] < 3 * interval AND altitudeNow < model["atmosphereHeight"] {
		LOCAL meanSpeed IS (speedNow + measure["speed"]) / 2.
		IF meanSpeed > 50 {
			// the thrust is against the motion, so it takes energy out too and is not drag
			LOCAL drag IS -(energy - measure["energy"]) / (now - measure["UT"]) / meanSpeed - (thrustAccel + measure["thrustAccel"]) / 2.
			LOCAL unitForce IS dragForceAt(model["dragEnv"], (altitudeNow + measure["altitude"]) / 2, meanSpeed) / model["dragEnv"]["Scale"].
			IF drag > 0.1 AND unitForce > 0 SET found TO drag * (massNow + measure["mass"]) / 2 / unitForce.
		}
	}
	SET measure["UT"] TO now.
	SET measure["energy"] TO energy.
	SET measure["speed"] TO speedNow.
	SET measure["altitude"] TO altitudeNow.
	SET measure["mass"] TO massNow.
	SET measure["thrustAccel"] TO thrustAccel.
	SET measure["stage"] TO STAGE:NUMBER.
	RETURN found.
}

// The surface speed that the planned burn has at an altitude, from the profile of the solve (see landBurnLogPredicted), which goes
// down in altitude. Outside it, the speed of its nearer end.
FUNCTION landBurnPlanSpeed {
	PARAMETER profile.
	PARAMETER atAltitude.

	LOCAL lowIndex IS 0.
	LOCAL highIndex IS profile:LENGTH - 1.
	IF atAltitude >= profile[0][4] RETURN SQRT(profile[0][1]^2 + profile[0][2]^2).
	IF atAltitude <= profile[highIndex][4] RETURN SQRT(profile[highIndex][1]^2 + profile[highIndex][2]^2).
	UNTIL highIndex - lowIndex <= 1 {
		LOCAL middleIndex IS FLOOR((lowIndex + highIndex) / 2).
		IF profile[middleIndex][4] >= atAltitude SET lowIndex TO middleIndex.
		ELSE SET highIndex TO middleIndex.
	}
	LOCAL upper IS profile[lowIndex].
	LOCAL lower IS profile[highIndex].
	LOCAL upperSpeed IS SQRT(upper[1]^2 + upper[2]^2).
	LOCAL lowerSpeed IS SQRT(lower[1]^2 + lower[2]^2).
	LOCAL share IS 0.
	IF upper[4] > lower[4] SET share TO (upper[4] - atAltitude) / (upper[4] - lower[4]).
	RETURN upperSpeed + (lowerSpeed - upperSpeed) * share.
}

// The model's air (see simulateTrajectory): the drag force (N) at a position and velocity relative to the body
FUNCTION landBurnAir {
	PARAMETER model.
	PARAMETER shipPosition.
	PARAMETER shipVelocity.

	LOCAL atAltitude IS shipPosition:MAG - model["body"]:RADIUS.
	IF atAltitude >= model["atmosphereHeight"] RETURN V(0, 0, 0).
	LOCAL surfaceVelocity IS shipVelocity - VCRS(model["spinVector"], shipPosition).
	LOCAL speedNow IS surfaceVelocity:MAG.
	IF speedNow < 1 RETURN V(0, 0, 0).
	LOCAL dragShare IS 1.
	IF model:HASKEY("dragNow") SET dragShare TO model["dragNow"].
	RETURN surfaceVelocity * (-dragShare * dragForceAt(model["dragEnv"], atAltitude, speedNow) / speedNow).
}

// The model's thrust factor: the thrust at the air pressure of a position, over the thrust of the model's stages
FUNCTION landBurnThrustFactor {
	PARAMETER model.
	PARAMETER shipPosition.

	RETURN thrustTableValue(model["thrustTable"], atmosphereValue(model["dragEnv"]["Air"], "Pressure", shipPosition:MAG - model["body"]:RADIUS)) / model["thrustReference"].
}

// The axes of kOS turn with the body when the ship is low over it, so a vector that is kept for some seconds has to be turned to the
// axes as they are when it is used. This is the direction of the axes of the stars now; see landBurnFrameTurn.
FUNCTION landBurnFrame {
	RETURN LOOKDIRUP(SOLARPRIMEVECTOR, V(0, 1, 0)).
}

// what turns a vector from the axes of a landBurnFrame to the axes as they are now
FUNCTION landBurnFrameTurn {
	PARAMETER frameThen.
	RETURN landBurnFrame() * frameThen:INVERSE.
}

// Simulates the flight from here to the ground with no thrust and with the drag, and keeps its steps in the model ("coast": a list
// of LIST(UT, position, velocity), in the axes of "coastFrame"), for landBurnStateAt. The part above the atmosphere is left to the
// orbit. It stays empty when the orbit does not come into the atmosphere before it comes round again, the end of the sphere of
// influence or a day.
FUNCTION landBurnCoast {
	PARAMETER model.

	LOCAL groundBody IS model["body"].
	LOCAL startUT IS TIME:SECONDS.
	LOCAL horizonUT IS startUT + 86400.
	IF SHIP:ORBIT:ECCENTRICITY < 1 SET horizonUT TO MIN(horizonUT, startUT + SHIP:ORBIT:PERIOD).
	IF SHIP:ORBIT:HASNEXTPATCH SET horizonUT TO MIN(horizonUT, startUT + SHIP:ORBIT:NEXTPATCHETA - 1).
	LOCAL atmosphereRadius IS groundBody:RADIUS + groundBody:ATM:HEIGHT.
	IF (POSITIONAT(SHIP, startUT) - groundBody:POSITION):MAG > atmosphereRadius {
		// the steps are as in findImpactUT, and end at the last one that is still above the atmosphere
		LOCAL searchStep IS 10.
		LOCAL entered IS FALSE.
		UNTIL entered OR startUT + 10 > horizonUT {
			LOCAL abovePosition IS POSITIONAT(SHIP, startUT) - groundBody:POSITION.
			SET searchStep TO MIN(120, MAX(10, (abovePosition:MAG - atmosphereRadius) / (2 * MAX(1, VELOCITYAT(SHIP, startUT):ORBIT:MAG)))).
			IF (POSITIONAT(SHIP, startUT + searchStep) - groundBody:POSITION):MAG > atmosphereRadius SET startUT TO startUT + searchStep.
			ELSE IF searchStep > 10 AND (POSITIONAT(SHIP, startUT + 10) - groundBody:POSITION):MAG > atmosphereRadius SET startUT TO startUT + 10.
			ELSE SET entered TO TRUE.
		}
		IF NOT entered {
			model:ADD("coast", LIST()).
			RETURN.
		}
	}
	LOCAL startPosition IS POSITIONAT(SHIP, startUT) - groundBody:POSITION.
	LOCAL startVelocity IS VELOCITYAT(SHIP, startUT):ORBIT.
	LOCAL coastFrame IS landBurnFrame().
	LOCAL rows IS LIST(LIST(startUT, startPosition, startVelocity)).
	LOCAL coastModel IS LEXICON("mu", model["mu"], "body", groundBody, "stages", model["stages"], "step", 2, "spoolUp", 0, "spoolDown", 0,
		"initial", landBurnCoastInitial@, "control", landBurnCoastControl@, "event", landBurnCoastEvent@, "abort", landBurnAbortCheck@,
		"air", landBurnAir@, "dragEnv", model["dragEnv"], "atmosphereHeight", model["atmosphereHeight"],
		"spinVector", model["spinVector"], "centerOffset", model["centerOffset"], "frame", coastFrame, "rows", rows).
	simulateTrajectory(coastModel, LIST()).
	model:ADD("coast", rows).
	model:ADD("coastFrame", coastFrame).
}

// the coast starts from the first of its rows, and the thrust never does
FUNCTION landBurnCoastInitial {
	PARAMETER model.
	PARAMETER parameters.

	LOCAL firstRow IS model["rows"][0].
	RETURN LIST(firstRow[1], firstRow[2], firstRow[0], 1E12).
}

FUNCTION landBurnCoastControl {
	PARAMETER model.
	PARAMETER parameters.
	PARAMETER state.

	RETURN LIST(state["position"]:NORMALIZED, 0, FALSE, "", 1E9).
}

// keeps each step of the coast, and ends it where the bottom of the ship is at the ground
FUNCTION landBurnCoastEvent {
	PARAMETER model.
	PARAMETER parameters.
	PARAMETER state.

	model["rows"]:ADD(LIST(state["clock"], state["position"], state["velocity"])).
	LOCAL heightNow IS state["position"]:MAG - model["body"]:RADIUS.
	// (no ground is looked up higher than any mountain)
	IF heightNow > 12000 RETURN "".
	LOCAL lookupPosition IS landBurnFrameTurn(model["frame"]) * state["position"].
	IF model["spinVector"]:MAG > 0 SET lookupPosition TO ANGLEAXIS(-model["spinVector"]:MAG * (state["clock"] - TIME:SECONDS) * CONSTANT:RADTODEG, model["spinVector"]:NORMALIZED) * lookupPosition.
	IF heightNow - MAX(0, model["body"]:GEOPOSITIONOF(lookupPosition + model["body"]:POSITION):TERRAINHEIGHT) <= model["centerOffset"] RETURN "ground".
	RETURN "".
}

// Where the ship is at a UT while it has not ignited: LIST(position, velocity), relative to the body, in the axes as they are now.
// On the orbit, or with an atmosphere from the steps of the coast and the part of a step after the one before the time.
FUNCTION landBurnStateAt {
	PARAMETER model.
	PARAMETER atUT.

	LOCAL useOrbit IS NOT model:HASKEY("coast").
	IF NOT useOrbit SET useOrbit TO model["coast"]:LENGTH = 0.
	IF NOT useOrbit SET useOrbit TO atUT <= model["coast"][0][0].
	IF useOrbit RETURN LIST(POSITIONAT(SHIP, atUT) - model["body"]:POSITION, VELOCITYAT(SHIP, atUT):ORBIT).

	LOCAL rows IS model["coast"].
	// the rows are 2 s apart
	LOCAL rowIndex IS MIN(rows:LENGTH - 1, FLOOR((atUT - rows[0][0]) / 2)).
	UNTIL rowIndex <= 0 OR rows[rowIndex][0] <= atUT SET rowIndex TO rowIndex - 1.
	LOCAL row IS rows[rowIndex].
	LOCAL frameTurn IS landBurnFrameTurn(model["coastFrame"]).
	LOCAL shipPosition IS frameTurn * row[1].
	LOCAL shipVelocity IS frameTurn * row[2].
	LOCAL remainder IS MIN(2, atUT - row[0]).
	LOCAL acceleration IS burnGravity(shipPosition, model["mu"]) + landBurnAir(model, shipPosition, shipVelocity) / model["stages"][0]["wetMass"].
	RETURN LIST(shipPosition + shipVelocity * remainder + acceleration * (remainder^2 / 2), shipVelocity + acceleration * remainder).
}

// The model's start: the ship on its orbit, in free fall, at the ignition time (the first parameter, not before "earliest").
// The clock is the UT.
FUNCTION landBurnInitial {
	PARAMETER model.
	PARAMETER parameters.

	LOCAL ignitionUT IS MAX(parameters[0], model["earliest"]).
	LOCAL start IS landBurnStateAt(model, ignitionUT).
	IF model:HASKEY("dragNow") SET model["dragNow"] TO 1.
	// the axes that the simulated burn is in, for landBurnEndHeight
	IF model:HASKEY("air") SET model["simFrame"] TO landBurnFrame().
	RETURN LIST(start[0], start[1], ignitionUT, ignitionUT + model["startDelay"]).
}

// The model's control: full throttle against the velocity relative to the surface, until that is gone. The steps get short as the
// speed gets low, so that the end is found accurately. simulateTrajectory holds the direction for the whole step, but the ship turns
// with its velocity all the time, so the direction is the one half way through the step. The direction at the start of the step is
// always flatter than the ship's, and made the simulated burn end about 140 m too low.
FUNCTION landBurnControl {
	PARAMETER model.
	PARAMETER parameters.
	PARAMETER state.

	LOCAL shipPosition IS state["position"].
	LOCAL surfaceVelocity IS state["velocity"] - VCRS(model["spinVector"], shipPosition).
	LOCAL speedNow IS surfaceVelocity:MAG.
	LOCAL steerDirection IS shipPosition:NORMALIZED.
	IF speedNow > 0.000001 SET steerDirection TO -surfaceVelocity / speedNow.
	// below full throttle only for engines that can be
	LOCAL throttleNow IS 1.
	IF state["throttleable"] SET throttleNow TO MAX(model["planThrottle"], state["minThrottle"]).
	IF model:HASKEY("dragNow") AND state["stageIndex"] > 0 SET model["dragNow"] TO model["dragAfterStaging"].
	LOCAL stepLimit IS 1E9.
	IF state["fullAccel"] > 0 SET stepLimit TO MAX(0.02, speedNow / (4 * state["fullAccel"])).
	IF speedNow > 0.000001 {
		LOCAL halfStep IS MIN(model["step"], stepLimit) / 2.
		LOCAL middleVelocity IS surfaceVelocity + (burnGravity(shipPosition, model["mu"]) + steerDirection * (state["fullAccel"] * throttleNow)) * halfStep.
		IF middleVelocity:MAG > 0.000001 SET steerDirection TO -middleVelocity:NORMALIZED.
	}
	RETURN LIST(steerDirection, throttleNow, FALSE, "", stepLimit).
}

// The model's abort check, which the simulation calls every few steps: it is also where the ship is kept engine first while a solve
// in the atmosphere runs
FUNCTION landBurnAbortCheck {
	IF SHIP:ALTITUDE < SHIP:BODY:ATM:HEIGHT AND SHIP:BODY:ATM:EXISTS SET globalSteer TO -VELOCITY:SURFACE.
	RETURN abortKeyPressed().
}

// The model's event: the burn has stopped the ship (the speed relative to the surface is under stopSpeed). It is an event and not the
// control's end because simulateTrajectory goes on for a step with no thrust after the control ends, which would drop the ship by
// a few meters before the end is read.
FUNCTION landBurnEvent {
	PARAMETER model.
	PARAMETER parameters.
	PARAMETER state.

	// the final simulation of a solve keeps its steps, for the predicted log
	IF model:HASKEY("trace") model["trace"]:ADD(LIST(state["clock"], state["position"], state["velocity"], state["mass"], state["level"])).
	IF (state["velocity"] - VCRS(model["spinVector"], state["position"])):MAG < model["stopSpeed"] RETURN "stopped".
	RETURN "".
}

// How high the bottom of the ship is above the ground where a simulated burn ended (m). The end position is turned back by the
// rotation of the body since now, because the ground is looked up on the body as it is now.
FUNCTION landBurnEndHeight {
	PARAMETER model.
	PARAMETER flight.

	LOCAL endPosition IS flight["position"].
	IF model:HASKEY("simFrame") SET endPosition TO landBurnFrameTurn(model["simFrame"]) * endPosition.
	LOCAL spinVector IS model["spinVector"].
	LOCAL lookupPosition IS endPosition.
	IF spinVector:MAG > 0 {
		LOCAL turnAngle IS spinVector:MAG * (flight["clock"] - TIME:SECONDS) * CONSTANT:RADTODEG.
		SET lookupPosition TO ANGLEAXIS(-turnAngle, spinVector:NORMALIZED) * endPosition.
	}
	LOCAL groundHeight IS landBurnGroundHeight(model, lookupPosition).
	RETURN endPosition:MAG - model["body"]:RADIUS - groundHeight - model["centerOffset"].
}

// Where a simulated burn ended on the ground, as the body is now: a lexicon of "lat" and "lng" (degrees), "point" (terrain height at that
// point, m) and "envelope" (the highest terrain that the end height is measured against, see landBurnGroundHeight, m).
FUNCTION landBurnEndGround {
	PARAMETER model.
	PARAMETER flight.

	LOCAL spinVector IS model["spinVector"].
	LOCAL endPosition IS flight["position"].
	IF model:HASKEY("simFrame") SET endPosition TO landBurnFrameTurn(model["simFrame"]) * endPosition.
	LOCAL lookupPosition IS endPosition.
	IF spinVector:MAG > 0 {
		LOCAL turnAngle IS spinVector:MAG * (flight["clock"] - TIME:SECONDS) * CONSTANT:RADTODEG.
		SET lookupPosition TO ANGLEAXIS(-turnAngle, spinVector:NORMALIZED) * endPosition.
	}
	LOCAL endSpot IS model["body"]:GEOPOSITIONOF(lookupPosition + model["body"]:POSITION).
	RETURN LEXICON("lat", endSpot:LAT, "lng", endSpot:LNG, "point", endSpot:TERRAINHEIGHT, "envelope", landBurnGroundHeight(model, lookupPosition)).
}

// The height of the ground (m above the body's datum, not below 0) that the end of the burn has to clear: the highest terrain in a strip
// of the ground along the ground track of the burn, centered on the position. The strip reaches "terrainAlong" meters each way along
// the track (the end of the burn moves along it when the ignition moves, or the prediction is off in time) and "terrainAcross" meters
// each way across it, in a grid of 5 by 3 points. The ground track is taken as the way from where the ship is now to the position.
// The height at the one point cannot be trusted, because the end moves along the ground by hundreds of meters for each second that the
// ignition moves, over terrain that rises and falls by as much; the highest of the points near it can.
// Passed the following
//			model (lexicon, "body", "terrainAlong" and "terrainAcross")
//			lookupPosition (vector, relative to the body, in the frame of the body as it is now)
// Returns a scalar, m
FUNCTION landBurnGroundHeight {
	PARAMETER model.
	PARAMETER lookupPosition.

	LOCAL groundBody IS model["body"].
	LOCAL highest IS MAX(0, groundBody:GEOPOSITIONOF(lookupPosition + groundBody:POSITION):TERRAINHEIGHT).
	IF model["terrainAlong"] <= 0 AND model["terrainAcross"] <= 0 RETURN highest.
	LOCAL upDirection IS lookupPosition:NORMALIZED.
	LOCAL alongDirection IS VXCL(upDirection, lookupPosition + groundBody:POSITION).
	IF alongDirection:MAG < 1 SET alongDirection TO VXCL(upDirection, V(0, 1, 0)).
	IF alongDirection:MAG < 0.001 SET alongDirection TO VXCL(upDirection, V(1, 0, 0)).
	SET alongDirection TO alongDirection:NORMALIZED.
	LOCAL acrossDirection IS VCRS(upDirection, alongDirection).
	FOR alongFraction IN LIST(-1, -0.5, 0, 0.5, 1) {
		FOR acrossFraction IN LIST(-1, 0, 1) {
			IF alongFraction <> 0 OR acrossFraction <> 0 {
				LOCAL samplePosition IS lookupPosition + alongDirection * (alongFraction * model["terrainAlong"]) + acrossDirection * (acrossFraction * model["terrainAcross"]).
				LOCAL sampleHeight IS groundBody:GEOPOSITIONOF(samplePosition + groundBody:POSITION):TERRAINHEIGHT.
				IF sampleHeight > highest SET highest TO sampleHeight.
			}
		}
	}
	RETURN highest.
}

// The model's residual: the height that the burn ends at, less the margin. Positive when the ignition is too early.
FUNCTION landBurnResidual {
	PARAMETER model.
	PARAMETER parameters.

	LOCAL flight IS simulateTrajectory(model, parameters).
	RETURN LIST(landBurnEndHeight(model, flight) - model["margin"]).
}

// The logs of a run. One lexicon of the path of each file and its header (every row starts with the time that the run started, to tell
// the runs of one file apart). The rows wait in a buffer in the model until there is a connection to the archive.
//   RK4Result.csv    one row per run: the prediction against what the burn did
//   RK4Flight.csv    the ship while it waits and burns, every 0.25 s while burning
//   RK4Predicted.csv the simulated burn that the solve ended with, at the simulation's steps (compare with RK4Flight by UT)
//   RK4Events.csv    what happened and when: the solve, the stages, the warp, the ignition, thrust drops, the cutoff
//   RK4Steps.csv     every simulation the ignition search ran
//   RK4Coast.csv     with an atmosphere, the simulated flight before the ignition, every 10 s (compare with RK4Flight by UT)
FUNCTION landBurnLogHeaders {
	RETURN LEXICON(
		"0:Logs/RK4Result.csv", "",
		"0:Logs/RK4Flight.csv", "Run Start,UT,Phase,Since Start,Altitude,Height Above Ground,Vertical Speed,Surface Speed,Ground Speed,Throttle,Engine Thrust,Engines Lit,Mass,Stage,Steering Error,Latitude,Longitude,Warp Rate,Required Accel,Max Accel",
		"0:Logs/RK4Predicted.csv", "Run Start,UT,Since Ignition,Altitude,Height Above Ground,Vertical Speed,Surface Speed,Mass,Thrust Level",
		"0:Logs/RK4Events.csv", "Run Start,UT,Event,Detail",
		"0:Logs/RK4Steps.csv", "Run Start,Phase,Ignition UT,Seconds From Run Start,Miss,Simulation",
		"0:Logs/RK4Coast.csv", "Run Start,UT,Altitude,Surface Speed").
}

// A lexicon of an empty buffer (list of rows) for each log file.
FUNCTION landBurnLogBuffers {
	LOCAL buffers IS LEXICON().
	FOR logPath IN landBurnLogHeaders():KEYS buffers:ADD(logPath, LIST()).
	RETURN buffers.
}

// Adds a row (without the run start) to the buffer of a log file.
FUNCTION landBurnLog {
	PARAMETER model.
	PARAMETER logPath.
	PARAMETER rowText.

	model["buffers"][logPath]:ADD(model["runStart"] + "," + rowText).
}

// The items of a list joined with commas, as text.
FUNCTION landBurnJoin {
	PARAMETER items.

	LOCAL joined IS "".
	LOCAL atStart IS TRUE.
	FOR eachItem IN items {
		IF atStart SET atStart TO FALSE.
		ELSE SET joined TO joined + ",".
		SET joined TO joined + eachItem.
	}
	RETURN joined.
}

// Adds a row to a log file from a lexicon: the keys are the header (taken the first time that the file is made) and the values the row.
FUNCTION landBurnLogRecord {
	PARAMETER model.
	PARAMETER logPath.
	PARAMETER recordLexicon.

	SET model["headers"][logPath] TO "Run Start," + landBurnJoin(recordLexicon:KEYS).
	landBurnLog(model, logPath, landBurnJoin(recordLexicon:VALUES)).
}

// Adds a row to the events log: the time, the name of the event and a text (commas in it are turned to semicolons).
FUNCTION landBurnNote {
	PARAMETER model.
	PARAMETER eventName.
	PARAMETER detailText.

	landBurnLog(model, model["eventsPath"], TIME:SECONDS + "," + eventName + "," + detailText:REPLACE(",", ";")).
}

// Writes the buffered rows to the archive when there is a connection to it (and the header first, in a file that is not there yet).
FUNCTION landBurnFlush {
	PARAMETER model.

	IF NOT connectionToKSC() RETURN.
	LOCAL headers IS model["headers"].
	FOR logPath IN model["buffers"]:KEYS {
		LOCAL rows IS model["buffers"][logPath].
		IF rows:LENGTH > 0 {
			IF NOT EXISTS(logPath) LOG headers[logPath] TO logPath.
			FOR eachRow IN rows LOG eachRow TO logPath.
			rows:CLEAR().
		}
	}
}

// How many buffered rows have not been written yet.
FUNCTION landBurnUnsent {
	PARAMETER model.

	LOCAL unsent IS 0.
	FOR logPath IN model["buffers"]:KEYS SET unsent TO unsent + model["buffers"][logPath]:LENGTH.
	RETURN unsent.
}

// The thrust the lit engines give now. Returns a LIST of the thrust (N) and the number of engines lit.
FUNCTION landBurnEngineThrust {
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	LOCAL totalThrust IS 0.
	LOCAL litCount IS 0.
	FOR oneEngine IN engineList {
		IF oneEngine:IGNITION AND NOT oneEngine:FLAMEOUT {
			SET litCount TO litCount + 1.
			SET totalThrust TO totalThrust + oneEngine:THRUST * 1000.
		}
	}
	RETURN LIST(totalThrust, litCount).
}

// The terminal of this script fits the 50 columns that kOS opens with. The labels are printed once for each screen (landBurnLayout) and
// each value is printed over its own place with AT, with a fixed number of decimals and a fixed width, so that nothing moves as digits
// come and go.
// Prints a line of text over a whole row.
FUNCTION landBurnRow {
	PARAMETER rowNumber.
	PARAMETER text.

	PRINT text:PADRIGHT(49):SUBSTRING(0, 49) AT (0, rowNumber).
}

// Prints a number at a place, with a number of decimals, padded to a width.
FUNCTION landBurnValue {
	PARAMETER column.
	PARAMETER rowNumber.
	PARAMETER value.
	PARAMETER decimals.
	PARAMETER width.

	PRINT screenNumber(value, decimals, width) AT (column, rowNumber).
}

// Clears the terminal and prints the labels of a screen ("wait" or "burn"), when it is not the one shown.
FUNCTION landBurnLayout {
	PARAMETER panel.
	PARAMETER layoutName.

	IF panel["layout"] = layoutName RETURN.
	SET panel["layout"] TO layoutName.
	CLEARSCREEN.
	IF layoutName = "wait" {
		PRINT "Simulations        in         s" AT (0, 1).
		PRINT "Planned burn              s" AT (0, 2).
		PRINT "Ends              m up (aim          m)" AT (0, 3).
		PRINT "Warp ends in              s game          s real" AT (0, 5).
		PRINT "Ignition in               s" AT (0, 6).
		PRINT "Height                    m" AT (0, 8).
		PRINT "Vertical speed            m/s" AT (0, 9).
		PRINT "Horizontal speed          m/s" AT (0, 10).
		PRINT "Stop lat                lng" AT (0, 12).
		PRINT "Terrain there             m" AT (0, 13).
		PRINT "Ground slope              deg" AT (0, 14).
		PRINT "Downhill toward           deg" AT (0, 15).
		PRINT "Terrain below             m" AT (0, 16).
		PRINT "Press End to abort" AT (0, 18).
	} ELSE {
		PRINT "Burn time        s of        s  warp    x" AT (0, 1).
		PRINT "Height above ground             m" AT (0, 2).
		PRINT "Final margin target             m" AT (0, 3).
		PRINT "Margin if stopped now           m" AT (0, 4).
		PRINT "Stopping distance               m" AT (0, 5).
		PRINT "Speed m/s       Current      Plan     Delta" AT (0, 7).
		PRINT "Vertical" AT (0, 8).
		PRINT "Horizontal" AT (0, 9).
		PRINT "Surface" AT (0, 10).
		PRINT "Height, m" AT (0, 11).
		PRINT "Throttle        %   Thrust          kN" AT (0, 13).
		PRINT "Accel           of          m/s2  Engines" AT (0, 14).
		PRINT "Mass            t   Fuel            kg" AT (0, 15).
		PRINT "Delta V left            m/s" AT (0, 16).
		PRINT "Time to stop            s at full thrust" AT (0, 17).
		PRINT "Steering error          deg" AT (0, 18).
		PRINT "Gravity                 m/s2" AT (0, 19).
		PRINT "Ground slope              deg" AT (0, 21).
		PRINT "Downhill toward           deg" AT (0, 22).
		PRINT "Terrain below             m" AT (0, 23).
		PRINT "Stop point away           m" AT (0, 24).
		PRINT "Bearing to it             deg" AT (0, 25).
		PRINT "Latitude                " AT (0, 26).
		PRINT "Longitude               " AT (0, 27).
		PRINT "Press End to abort" AT (0, 30).
	}
}

// The plan of the burn at a time since the ignition, by linear interpolation of the profile (see landBurnLogPredicted): a list of the time,
// the vertical speed, the horizontal speed (m/s) and the height above the ground (m). Before the ignition or after the end it is the first or
// last of the profile.
FUNCTION landBurnPlanAt {
	PARAMETER profile.
	PARAMETER since.

	LOCAL lastIndex IS profile:LENGTH - 1.
	IF since <= profile[0][0] RETURN profile[0].
	IF since >= profile[lastIndex][0] RETURN profile[lastIndex].
	LOCAL lowIndex IS 0.
	LOCAL highIndex IS lastIndex.
	UNTIL highIndex - lowIndex <= 1 {
		LOCAL middleIndex IS FLOOR((lowIndex + highIndex) / 2).
		IF profile[middleIndex][0] <= since SET lowIndex TO middleIndex.
		ELSE SET highIndex TO middleIndex.
	}
	LOCAL lowerRow IS profile[lowIndex].
	LOCAL upperRow IS profile[highIndex].
	LOCAL fraction IS (since - lowerRow[0]) / MAX(0.000001, upperRow[0] - lowerRow[0]).
	RETURN LIST(since, lowerRow[1] + fraction * (upperRow[1] - lowerRow[1]), lowerRow[2] + fraction * (upperRow[2] - lowerRow[2]), lowerRow[3] + fraction * (upperRow[3] - lowerRow[3])).
}

// The slope of the ground under the ship from the terrain 20 m to each side of it: a lexicon of "slope" (degrees), "downhill" (heading of the
// downhill direction, degrees from north) and "terrain" (the height of the ground under the ship, m).
FUNCTION landBurnSlope {
	LOCAL groundBody IS SHIP:BODY.
	LOCAL here IS SHIP:GEOPOSITION.
	LOCAL probeDistance IS 20.
	LOCAL latitudeStep IS probeDistance / groundBody:RADIUS * CONSTANT:RADTODEG.
	LOCAL longitudeStep IS latitudeStep / MAX(0.01, COS(here:LAT)).
	LOCAL northRise IS groundBody:GEOPOSITIONLATLNG(MIN(89.9, here:LAT + latitudeStep), here:LNG):TERRAINHEIGHT - groundBody:GEOPOSITIONLATLNG(MAX(-89.9, here:LAT - latitudeStep), here:LNG):TERRAINHEIGHT.
	LOCAL eastRise IS groundBody:GEOPOSITIONLATLNG(here:LAT, here:LNG + longitudeStep):TERRAINHEIGHT - groundBody:GEOPOSITIONLATLNG(here:LAT, here:LNG - longitudeStep):TERRAINHEIGHT.
	LOCAL gradient IS SQRT(northRise^2 + eastRise^2) / (2 * probeDistance).
	LOCAL downhillHeading IS ARCTAN2(-eastRise, -northRise).
	IF downhillHeading < 0 SET downhillHeading TO downhillHeading + 360.
	RETURN LEXICON("slope", ARCTAN(gradient), "downhill", downhillHeading, "terrain", here:TERRAINHEIGHT).
}

// The terminal while the ship waits for the ignition: the plan, the countdown to the end of the on-rails warp and to the ignition, and the
// ship now. Passed the panel (see the main flow), the result of the solve, the UT that the warp ends at (0 when there is no warp), the
// UT of the ignition and TRUE when no burn is going to be made.
FUNCTION landBurnWaitPanel {
	PARAMETER panel.
	PARAMETER burnInfo.
	PARAMETER warpEndUT.
	PARAMETER ignitionAt.
	PARAMETER noBurn.

	IF TIME:SECONDS < panel["nextUT"] AND NOT noBurn RETURN.
	SET panel["nextUT"] TO TIME:SECONDS + 0.25.
	IF TIME:SECONDS >= panel["slopeUT"] {
		SET panel["slope"] TO landBurnSlope().
		SET panel["slopeUT"] TO TIME:SECONDS + 1.
	}
	landBurnLayout(panel, "wait").
	LOCAL rate IS KUNIVERSE:TIMEWARP:RATE.
	IF noBurn landBurnRow(0, "NO BURN WILL BE MADE: " + burnInfo["reason"]).
	ELSE landBurnRow(0, "SUICIDE BURN - waiting for the ignition").
	landBurnValue(12, 1, burnInfo["evaluations"], 0, 4).
	landBurnValue(22, 1, burnInfo["seconds"], 1, 6).
	landBurnValue(16, 2, burnInfo["burnTime"], 1, 9).
	landBurnValue(8, 3, burnInfo["endHeight"], 1, 8).
	landBurnValue(29, 3, burnInfo["endHeight"] - burnInfo["miss"], 1, 8).
	IF NOT noBurn {
		LOCAL untilWarpEnd IS MAX(0, warpEndUT - TIME:SECONDS).
		landBurnValue(16, 5, untilWarpEnd, 1, 9).
		landBurnValue(33, 5, untilWarpEnd / MAX(1, rate), 1, 8).
		landBurnValue(16, 6, MAX(0, ignitionAt - TIME:SECONDS), 1, 9).
	}
	landBurnValue(16, 8, heightAboveGround(), 0, 9).
	landBurnValue(16, 9, VERTICALSPEED, 1, 9).
	landBurnValue(16, 10, SHIP:GROUNDSPEED, 1, 9).
	landBurnValue(9, 12, panel["stopSpot"]:LAT, 4, 10).
	landBurnValue(28, 12, panel["stopSpot"]:LNG, 4, 10).
	landBurnValue(16, 13, burnInfo["endGround"]["point"], 0, 9).
	landBurnValue(16, 14, panel["slope"]["slope"], 1, 9).
	landBurnValue(16, 15, panel["slope"]["downhill"], 0, 9).
	landBurnValue(16, 16, panel["slope"]["terrain"], 0, 9).
}

// The terminal during the burn, four times a second: the height and margin, the speed now against the plan, the engine, the mass and
// delta V, the ground and the stop point. Passed the panel (see the main flow), the name of the phase and a line of extra text.
FUNCTION landBurnPanel {
	PARAMETER panel.
	PARAMETER phaseText.
	PARAMETER extraText.

	IF TIME:SECONDS < panel["nextUT"] AND panel["layout"] = "burn" RETURN.
	SET panel["nextUT"] TO TIME:SECONDS + 0.25.
	IF TIME:SECONDS >= panel["slopeUT"] {
		SET panel["slope"] TO landBurnSlope().
		SET panel["slopeUT"] TO TIME:SECONDS + 0.5.
	}
	landBurnLayout(panel, "burn").
	LOCAL since IS TIME:SECONDS - panel["startUT"].
	LOCAL heightNow IS heightAboveGround().
	LOCAL speedNow IS VELOCITY:SURFACE:MAG.
	LOCAL verticalNow IS VERTICALSPEED.
	LOCAL horizontalNow IS SHIP:GROUNDSPEED.
	LOCAL plan IS landBurnPlanAt(panel["profile"], since).
	LOCAL planSpeed IS SQRT(plan[1]^2 + plan[2]^2).
	LOCAL massNow IS SHIP:MASS.
	LOCAL accelMax IS 0.
	IF massNow > 0 SET accelMax TO SHIP:AVAILABLETHRUST / massNow.
	LOCAL gravityNow IS SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)^2.
	LOCAL pathGravity IS 0.
	IF speedNow > 0.1 SET pathGravity TO gravityNow * MAX(0, -verticalNow) / speedNow.
	LOCAL stopAccel IS MAX(0.01, accelMax - pathGravity).
	LOCAL stopDistance IS speedNow^2 / (2 * stopAccel).
	LOCAL thrustNow IS landBurnEngineThrust().
	LOCAL propellantLeft IS MAX(0, panel["propellant"] - MAX(0, panel["massAtStart"] - massNow * 1000)).
	LOCAL deltaVAvailable IS 0.
	IF massNow * 1000 > propellantLeft AND propellantLeft > 0 SET deltaVAvailable TO panel["exhaustSpeed"] * LN(massNow * 1000 / (massNow * 1000 - propellantLeft)).
	LOCAL stopSpot IS panel["stopSpot"].

	landBurnRow(0, "SUICIDE BURN - " + phaseText).
	landBurnValue(10, 1, since, 1, 6).
	landBurnValue(22, 1, panel["plannedBurn"], 1, 6).
	landBurnValue(37, 1, KUNIVERSE:TIMEWARP:RATE, 0, 3).
	landBurnValue(22, 2, heightNow, 1, 9).
	landBurnValue(22, 3, panel["margin"], 1, 9).
	landBurnValue(22, 4, heightNow - stopDistance, 1, 9).
	landBurnValue(22, 5, stopDistance, 1, 9).
	// the columns of the speed table: the current value, the plan and the difference
	LOCAL tableRows IS LIST(LIST(8, verticalNow, plan[1], 2), LIST(9, horizontalNow, plan[2], 2), LIST(10, speedNow, planSpeed, 2), LIST(11, heightNow, plan[3], 0)).
	FOR tableRow IN tableRows {
		landBurnValue(13, tableRow[0], tableRow[1], tableRow[3], 10).
		landBurnValue(23, tableRow[0], tableRow[2], tableRow[3], 10).
		landBurnValue(33, tableRow[0], tableRow[1] - tableRow[2], tableRow[3], 10).
	}
	landBurnValue(9, 13, globalThrottle * 100, 0, 6).
	landBurnValue(27, 13, thrustNow[0] / 1000, 1, 8).
	landBurnValue(7, 14, thrustNow[0] / (massNow * 1000), 2, 7).
	landBurnValue(19, 14, accelMax, 2, 7).
	landBurnValue(42, 14, thrustNow[1], 0, 3).
	landBurnValue(7, 15, massNow, 2, 8).
	landBurnValue(27, 15, propellantLeft, 0, 8).
	landBurnValue(14, 16, deltaVAvailable, 0, 9).
	landBurnValue(14, 17, speedNow / stopAccel, 1, 9).
	landBurnValue(14, 18, VANG(SHIP:FACING:FOREVECTOR, -VELOCITY:SURFACE), 1, 9).
	landBurnValue(14, 19, gravityNow, 2, 9).
	landBurnValue(16, 21, panel["slope"]["slope"], 1, 9).
	landBurnValue(16, 22, panel["slope"]["downhill"], 0, 9).
	landBurnValue(16, 23, panel["slope"]["terrain"], 0, 9).
	landBurnValue(16, 24, VXCL(SHIP:UP:VECTOR, stopSpot:POSITION):MAG, 0, 9).
	landBurnValue(16, 25, stopSpot:BEARING, 1, 9).
	landBurnValue(16, 26, SHIP:LATITUDE, 4, 9).
	landBurnValue(16, 27, SHIP:LONGITUDE, 4, 9).
	landBurnRow(29, extraText).
}

// Adds a row of the ship's state to the flight log, and writes the buffers.
// Passed the following
//			phase (string, "wait", "burn" or "cutoff")
//			startUT (scalar, UT that the "since start" column counts from: the ignition)
//			requiredAccel, maxAccel (scalars, m/s^2, the thrust acceleration that the braking asked for and the ship can give; 0 when not braking)
FUNCTION landBurnSample {
	PARAMETER model.
	PARAMETER phase.
	PARAMETER startUT.
	PARAMETER requiredAccel IS 0.
	PARAMETER maxAccel IS 0.

	LOCAL engineState IS landBurnEngineThrust().
	landBurnLog(model, model["flightPath"], TIME:SECONDS + "," + phase + "," + (TIME:SECONDS - startUT) + "," + SHIP:ALTITUDE + "," + heightAboveGround() +
		"," + VERTICALSPEED + "," + VELOCITY:SURFACE:MAG + "," + SHIP:GROUNDSPEED + "," + globalThrottle + "," + engineState[0] + "," + engineState[1] +
		"," + SHIP:MASS * 1000 + "," + STAGE:NUMBER + "," + VANG(SHIP:FACING:FOREVECTOR, -VELOCITY:SURFACE) + "," + SHIP:LATITUDE + "," + SHIP:LONGITUDE + "," + KUNIVERSE:TIMEWARP:RATE + "," + requiredAccel + "," + maxAccel).
	landBurnFlush(model).
}

// Writes the simulated burn that the trace of the model holds to the predicted log, at the simulation's steps. Returns a list of the
// plan, one list for each step: the time since the ignition (s), the vertical and horizontal speeds relative to the surface (m/s) and the
// height above the ground at the one point (m). The height above the
// ground there is the height above the terrain at the one point under it (not the highest nearby that the solve aims above).
FUNCTION landBurnLogPredicted {
	PARAMETER model.
	PARAMETER ignitionUT.

	LOCAL alongKept IS model["terrainAlong"].
	LOCAL acrossKept IS model["terrainAcross"].
	SET model["terrainAlong"] TO 0.
	SET model["terrainAcross"] TO 0.
	LOCAL profile IS LIST().
	FOR sample IN model["trace"] {
		LOCAL samplePosition IS sample[1].
		LOCAL sampleVelocity IS sample[2].
		LOCAL height IS landBurnEndHeight(model, LEXICON("position", samplePosition, "clock", sample[0])).
		LOCAL surfaceVelocity IS sampleVelocity - VCRS(model["spinVector"], samplePosition).
		LOCAL surfaceVertical IS VDOT(surfaceVelocity, samplePosition:NORMALIZED).
		profile:ADD(LIST(sample[0] - ignitionUT, surfaceVertical, SQRT(MAX(0, surfaceVelocity:MAG^2 - surfaceVertical^2)), height, samplePosition:MAG - model["body"]:RADIUS)).
		landBurnLog(model, model["predictedPath"], sample[0] + "," + (sample[0] - ignitionUT) + "," + (samplePosition:MAG - model["body"]:RADIUS) + "," + height +
			"," + VDOT(sampleVelocity, samplePosition:NORMALIZED) + "," + (sampleVelocity - VCRS(model["spinVector"], samplePosition)):MAG + "," + sample[3] + "," + sample[4]).
	}
	SET model["terrainAlong"] TO alongKept.
	SET model["terrainAcross"] TO acrossKept.
	RETURN profile.
}

// The end height of a burn that is lit at the given time, less the margin (m): positive when the burn ends higher than the margin.
// Counts the simulations in the model, logs each in the steps log, and leaves the simulation in model["lastRun"]: a lexicon of
// "flight" (see simulateTrajectory), "trace" (its steps, for the predicted log) and "frame" (its axes, with an atmosphere).
FUNCTION landBurnTry {
	PARAMETER model.
	PARAMETER ignitionUT.

	SET model["evaluations"] TO model["evaluations"] + 1.
	LOCAL startState IS landBurnInitial(model, LIST(ignitionUT)).
	LOCAL trace IS LIST(LIST(startState[2], startState[0], startState[1], model["stages"][0]["wetMass"], 0)).
	SET model["trace"] TO trace.
	LOCAL flight IS simulateTrajectory(model, LIST(ignitionUT)).
	model:REMOVE("trace").
	LOCAL miss IS landBurnEndHeight(model, flight) - model["margin"].
	LOCAL tryRun IS LEXICON("flight", flight, "trace", trace).
	IF model:HASKEY("simFrame") tryRun:ADD("frame", model["simFrame"]).
	SET model["lastRun"] TO tryRun.
	landBurnLog(model, model["stepsPath"], model["phase"] + "," + ignitionUT + "," + (ignitionUT - model["runStart"]) + "," + miss + "," + model["evaluations"]).
	landBurnRow(4, "Simulation " + screenNumber(model["evaluations"], 0, 3) + "  (" + model["phase"] + ")").
	landBurnRow(5, "Ignition in     " + screenNumber(ignitionUT - TIME:SECONDS, 1, 9) + " s").
	landBurnRow(6, "Ends above aim  " + screenNumber(miss, 1, 9) + " m").
	RETURN miss.
}

// Finds when to ignite: the latest ignition time at which the simulated burn still ends above the margin. The end height falls as the
// ignition is later, but over rough terrain it does so in a ragged way, with more than one time at which it crosses the margin, and a
// least squares fit (fitTrajectory) settles in one of the troughs between them. So the search keeps a time that ends above the margin
// and one that ends below it. It starts from an estimate (the seed): the time that the path reaches the ground (findImpactUT), less
// "seedFraction" of the time that a full throttle burn takes to take out the speed that the ship has there. Until it has both, it
// steps toward the margin by what the last two simulations say (the end height changes almost evenly with the ignition time),
// between 1 and 60 s. Then it places each try where the line between the two ends crosses the margin, with the "Illinois" rule that
// halves the weight of an end that has stayed, so that both ends close in. It stops at a time that ends less than "missResolution"
// above the margin, or when the two are within "timeResolution". The result is therefore always a time that the simulation says is
// safe. Where rough terrain gives more than one crossing, it is whichever the tries come to.
// Passed the following
//			marginDistance (scalar, m, height of the bottom of the ship above the ground where the burn should stop)
// Returns a lexicon of "startTime" (UT), "burnTime" (s), "endHeight" (m), "miss" (m, the end height less the margin: not negative
//		when the solve worked), "converged" (TRUE when the burn ends with the ship stopped above the margin), "reason" (string: "" when it
//		converged, otherwise "no impact" (the path does not reach the ground), "too late" (the earliest ignition ends below the margin),
//		"never fails" (every ignition up to the impact ends above it) or what ended the simulated burn), "evaluations" (simulations),
//		"iterations" (tries of the search), "seconds" (real time of the search), "endGround" (see landBurnEndGround), "profile" (see landBurnLogPredicted) and "model" (the model, which holds the log buffers)
FUNCTION landBurnSolve {
	PARAMETER marginDistance.
	PARAMETER leadTime IS 12.
	// the size of the drag as measured (m^2), and the run that the logs of this solve belong to; 0 for neither
	PARAMETER dragArea IS 0.
	PARAMETER runStart IS 0.

	LOCAL scanStep IS 10.
	LOCAL timeResolution IS 0.05.
	LOCAL missResolution IS 5.
	LOCAL seedFraction IS 0.6.
	LOCAL searchStart IS KUNIVERSE:REALWORLDTIME.
	LOCAL model IS landBurnModel(marginDistance, dragArea).
	IF runStart > 0 SET model["runStart"] TO runStart.
	SET model["earliest"] TO TIME:SECONDS + leadTime.
	landBurnNote(model, "start timing", "thrust " + ROUND(model["startDelay"], 3) + " s after the ignition command, spool up " + model["spoolUp"] + " s").
	landBurnNote(model, "solve start", "margin " + marginDistance + " m, earliest ignition " + model["earliest"] + ", center offset " + ROUND(model["centerOffset"], 2) + " m, body " + SHIP:BODY:NAME +
		", height " + ROUND(heightAboveGround(), 1) + " m, vertical speed " + ROUND(VERTICALSPEED, 1) + " m/s, surface speed " + ROUND(VELOCITY:SURFACE:MAG, 1) + " m/s").
	landBurnNote(model, "staging", "stage " + STAGE:NUMBER + " now, stagings numbered " + model["keepStage"] + " and lower are never done; staged in the simulation " + model["staged"]).
	LOCAL stageNumber IS 0.
	FOR oneStage IN model["stages"] {
		landBurnNote(model, "stage in model", stageNumber + ": thrust " + ROUND(oneStage["thrust"] / 1000, 1) + " kN, flow " + ROUND(oneStage["flowRate"], 2) + " kg/s, wet " + ROUND(oneStage["wetMass"], 0) +
			" kg, propellant " + ROUND(oneStage["propellant"], 0) + " kg, gap " + ROUND(oneStage["gap"], 2) + " s").
		SET stageNumber TO stageNumber + 1.
	}
	// what each engine of the current stage can draw (the engine reports the propellant it has access to, through crossfeed too; the stage
	// list above counts only the tanks that go with the stage)
	FOR oneEngine IN shipInfo["CurrentStage"]["Engines"] {
		LOCAL fuelText IS "".
		FOR fuelName IN oneEngine:CONSUMEDRESOURCES:KEYS {
			LOCAL consumed IS oneEngine:CONSUMEDRESOURCES[fuelName].
			SET fuelText TO fuelText + " " + fuelName + " " + ROUND(consumed:AMOUNT * resourceDensity(correctFuelName(fuelName)), 0) + " kg of " + ROUND(consumed:CAPACITY * resourceDensity(correctFuelName(fuelName)), 0) + " kg;".
		}
		landBurnNote(model, "engine fuel", oneEngine:TITLE + ":" + fuelText).
	}
	IF model:HASKEY("air") {
		landBurnNote(model, "drag", "size " + ROUND(model["dragEnv"]["Scale"], 2) + " m2" + (CHOOSE " (80% of the " + ROUND(dragArea, 2) + " measured)" IF dragArea > 0 ELSE " (low estimate from the ship's box)") + ", planned throttle " + model["planThrottle"]).
		// the coast of the simulation, to compare with the flight log
		FROM {LOCAL rowIndex IS 0.} UNTIL rowIndex >= model["coast"]:LENGTH STEP {SET rowIndex TO rowIndex + 5.} DO {
			LOCAL row IS model["coast"][rowIndex].
			landBurnLog(model, "0:Logs/RK4Coast.csv", row[0] + "," + (row[1]:MAG - SHIP:BODY:RADIUS) + "," + (row[2] - VCRS(model["spinVector"], row[1])):MAG).
		}
	}
	// with an atmosphere the ground is where the coast of the simulation ends, later than the orbit says
	LOCAL impactUT IS -1.
	IF model:HASKEY("coast") {
		IF model["coast"]:LENGTH > 1 SET impactUT TO model["coast"][model["coast"]:LENGTH - 1][0].
	}
	IF impactUT < 0 SET impactUT TO findImpactUT(model).
	IF impactUT < 0 landBurnNote(model, "impact", "none: the path does not reach the ground within an orbit, the sphere of influence or a day").
	ELSE landBurnNote(model, "impact", "UT " + impactUT + " (" + ROUND(impactUT - TIME:SECONDS, 1) + " s from now)").

	LOCAL safeUT IS model["earliest"].
	LOCAL safeMiss IS 0.
	LOCAL safeRun IS 0.
	LOCAL failUT IS model["earliest"].
	LOCAL reachedFailure IS FALSE.
	LOCAL iterations IS 0.
	LOCAL reason IS "".
	IF impactUT < 0 {
		SET reason TO "no impact".
	} ELSE {
		// the seed: the time that the stages take to give the surface speed at the impact at full throttle
		LOCAL impactState IS landBurnStateAt(model, impactUT).
		LOCAL impactSpeed IS (impactState[1] - VCRS(model["spinVector"], impactState[0])):MAG.
		LOCAL burnEstimate IS stagedBurnTimes(model["stages"], impactSpeed)[0].
		LOCAL seedUT IS MAX(model["earliest"], impactUT - seedFraction * burnEstimate).
		landBurnNote(model, "seed", "UT " + seedUT + " (" + ROUND(seedUT - TIME:SECONDS, 1) + " s from now): impact speed " + ROUND(impactSpeed, 1) + " m/s, burn estimate " + ROUND(burnEstimate, 1) + " s").

		SET model["phase"] TO "seek".
		LOCAL tryUT IS seedUT.
		LOCAL hasSafe IS FALSE.
		LOCAL hasFail IS FALSE.
		LOCAL safeWeight IS 0.
		LOCAL failWeight IS 0.
		LOCAL lastSide IS 0.
		LOCAL previousUT IS 0.
		LOCAL previousMiss IS 0.
		LOCAL searching IS TRUE.
		UNTIL NOT searching {
			SET iterations TO iterations + 1.
			LOCAL miss IS landBurnTry(model, tryUT).
			IF miss >= 0 {
				SET safeUT TO tryUT.
				SET safeMiss TO miss.
				SET safeRun TO model["lastRun"].
				SET safeWeight TO miss.
				IF lastSide = 1 SET failWeight TO failWeight / 2.
				SET lastSide TO 1.
				SET hasSafe TO TRUE.
			} ELSE {
				SET failUT TO tryUT.
				SET failWeight TO miss.
				IF lastSide = -1 SET safeWeight TO safeWeight / 2.
				SET lastSide TO -1.
				SET hasFail TO TRUE.
				// nothing safe so far: this is what is reported
				IF NOT hasSafe {
					SET safeUT TO tryUT.
					SET safeMiss TO miss.
					SET safeRun TO model["lastRun"].
				}
			}
			IF hasSafe AND safeMiss < missResolution {
				SET reachedFailure TO TRUE.
				SET searching TO FALSE.
			} ELSE IF hasSafe AND hasFail {
				SET model["phase"] TO "close".
				SET reachedFailure TO TRUE.
				LOCAL width IS failUT - safeUT.
				IF width < timeResolution SET searching TO FALSE.
				ELSE {
					LOCAL fraction IS safeWeight / MAX(0.000001, safeWeight - failWeight).
					SET tryUT TO safeUT + width * MAX(0.02, MIN(0.98, fraction)).
				}
			} ELSE IF (hasSafe AND safeUT >= impactUT) OR (hasFail AND failUT <= model["earliest"]) {
				SET searching TO FALSE.
			} ELSE {
				// later while the burn ends above the margin, earlier while it ends below
				LOCAL stepSign IS 1.
				IF miss < 0 SET stepSign TO -1.
				LOCAL stepLength IS scanStep.
				IF iterations > 1 AND tryUT <> previousUT {
					LOCAL slope IS (miss - previousMiss) / (tryUT - previousUT).
					// a little past where the line says, to get to the other side of the margin
					IF slope < 0 SET stepLength TO MIN(60, MAX(1, 1.1 * ABS(miss / slope))).
				}
				SET previousUT TO tryUT.
				SET previousMiss TO miss.
				SET tryUT TO MIN(impactUT, MAX(model["earliest"], tryUT + stepSign * stepLength)).
			}
			IF iterations >= 30 OR abortKeyPressed() SET searching TO FALSE.
		}
	}

	LOCAL startTime IS safeUT.
	LOCAL flight IS 0.
	LOCAL endHeight IS safeMiss + marginDistance.
	LOCAL burnLength IS 0.
	LOCAL profile IS LIST(LIST(0, 0, 0, 0, 0)).
	LOCAL endGround IS LEXICON("lat", 0, "lng", 0, "point", 0, "envelope", 0).
	IF reason = "" {
		// the simulation of the chosen time, with its steps for the predicted log
		SET flight TO safeRun["flight"].
		IF safeRun:HASKEY("frame") SET model["simFrame"] TO safeRun["frame"].
		SET model["trace"] TO safeRun["trace"].
		SET endHeight TO landBurnEndHeight(model, flight).
		SET endGround TO landBurnEndGround(model, flight).
		SET burnLength TO flight["burnTime"].
		SET profile TO landBurnLogPredicted(model, startTime).
		model:REMOVE("trace").
		IF safeMiss < 0 SET reason TO "too late".
		ELSE IF NOT reachedFailure SET reason TO "never fails".
		ELSE IF flight["endReason"] <> "stopped" SET reason TO "burn ends: " + flight["endReason"].
	}
	LOCAL solved IS reason = "".
	LOCAL searchSeconds IS KUNIVERSE:REALWORLDTIME - searchStart.
	landBurnNote(model, "solve end", "converged " + solved + ", reason '" + reason + "', start " + startTime + " (" + ROUND(startTime - TIME:SECONDS, 1) + " s from now), burn " + ROUND(burnLength, 1) +
		" s, end height " + ROUND(endHeight, 1) + " m, " + model["evaluations"] + " simulations, " + ROUND(searchSeconds, 1) + " s, ends over latitude " + ROUND(endGround["lat"], 5) + " longitude " + ROUND(endGround["lng"], 5) +
		", terrain there " + ROUND(endGround["point"], 1) + " m, highest near it " + ROUND(endGround["envelope"], 1) + " m").
	LOCAL reasonText IS "ok".
	IF reason <> "" SET reasonText TO reason.
	IF connectionToKSC() {
		IF NOT EXISTS("0:Logs/RK4Search.csv") LOG "Time,Start Time,Burn Time,End Height,Margin,Miss,Converged,Simulations,Iterations,Search Seconds,End Reason" TO "0:Logs/RK4Search.csv".
		LOG TIME:SECONDS + "," + startTime + "," + burnLength + "," + endHeight + "," + marginDistance + "," + (endHeight - marginDistance) + "," + solved +
			"," + model["evaluations"] + "," + iterations + "," + searchSeconds + "," + reasonText TO "0:Logs/RK4Search.csv".
	}
	landBurnFlush(model).
	RETURN LEXICON("startTime", startTime, "burnTime", burnLength, "endHeight", endHeight, "miss", endHeight - marginDistance, "converged", solved, "reason", reason,
		"evaluations", model["evaluations"], "iterations", iterations, "seconds", searchSeconds, "endGround", endGround, "profile", profile, "model", model).
}
