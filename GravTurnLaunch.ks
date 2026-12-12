@LAZYGLOBAL OFF.

// The altitude of the end of the gravity turn
// If there is an atmosphere, it defaults to 5km below the top.
// If there is not an atmosphere, it defaults to 25km.
PARAMETER gravTurnEnd IS "Default".
IF gravTurnEnd = "Default" {
	IF SHIP:BODY:ATM:EXISTS SET gravTurnEnd TO SHIP:BODY:ATM:HEIGHT - 5000.
	ELSE SET gravTurnEnd TO 25000.
} ELSE SET gravTurnEnd TO processScalarParameter(gravTurnEnd).

// The desired final inclination of the orbit
// Negative values are allowed; the finalLAN will be adjusted to compensate
PARAMETER finalInclination IS 0.

// The desired final longitude of the ascending node
// Note that this is relative to the Solar Prime Vector
// Default LAN means launch with the current LAN, whatever that is.
PARAMETER finalLAN IS "Current".

// Whether or not to trigger the initial stage. NOTE: this script does not read it at present, and always stages at launch.
// For a launch from Kerbin/Earth, this is true, but it might not be from Luna/the Mun
PARAMETER initialStage IS TRUE.

// An inclination this close to zero is zero for any practical purpose. A launch site is never exactly on the equator,
// so the launch window calculation would report an orbit like that as too low an inclination for the site.
IF ABS(finalInclination) < 0.01 SET finalInclination TO 0.

IF (finalInclination < 0) AND (finalLAN <> "Current") {
	SET finalLAN TO normalizeAngle360(finalLAN + 180).
	SET finalInclination TO ABS(finalInclination).
}

LOCAL mode IS 0.
// Mode 0 - Prelaunch
// Mode 1 - LF rampup
// Mode 2 - Vertical climb
// Mode 3 - Roll to the heading of the target plane
// Mode 4 - Gravity turn
// Mode 5 - Burn horizontal only
// Mode 6 - Maintain vertical speed of 0 m/s

LOCAL yawAuthority IS SIN(15).								// Sine of the most that the yaw control may swing the rocket from the target plane's heading.
LOCAL yawValue IS 0.										// yaw adjustment factor for inclination tuning
LOCAL PITCH_PID IS PIDLOOP(2.0, 0.25, 2.0, -5, 5).	// PID loop to control pitch
LOCAL gravTurnStart TO 1000.						// The altitude of the start of the gravity turn
LOCAL gravTurnExponent TO 0.740740741.	// The exponent used in the calculation of the gravity turn
LOCAL endMessage IS "Blank".						// Used to determine the reason for exiting the loop
LOCAL pitchValue IS 0.									// Used for calculating the desired pitch of the craft

// Maximum number of G's that the ship should go under for passenger comfort and safety. From mode 4 on it is set from
// maxGInitial and maxGFinal below, so this starting value is not used.
LOCAL maxGs IS 3.

// Max G related values. First is a delay before which maxGs is overridden to
// unrealistically high (maxGInitial). After the delay, maxG is set to maxGFinal.
LOCAL maxGDelay IS 90.
IF NOT isStock() SET maxGDelay TO 180.
LOCAL maxGInitial IS 20.
LOCAL maxGFinal IS 2.

LOCAL useYawPID IS (finalInclination <> 0).

// This is the position from the orbital plane PID. Input is the position from
// the orbital plane, output is speed toward or away from the plane.
// The proportional gain asks for 100 m/s of approach speed for every 10 km of error, up to 200 m/s.
LOCAL yawPos_PID IS PIDLOOP(0.01, 0.00001, 0.15).
SET yawPos_PID:MAXOUTPUT TO 200.
SET yawPos_PID:MINOUTPUT TO -yawPos_PID:MAXOUTPUT.
SET yawPos_PID:SETPOINT TO 0.
LOCAL yawPos_PIDReset IS FALSE.

// This is the speed to/from the orbital plane PID. Input is the speed toward
// or away from the orbital plane, output is the acceleration to get there.
// The default values assume an acceleration of 10 m/s^2 for every 200 m/s speed error.
LOCAL yawSpeed_PID IS PIDLOOP(-0.05, -0.01, -0.1).
SET yawSpeed_PID:MAXOUTPUT TO 10.
SET yawSpeed_PID:MINOUTPUT TO -yawSpeed_PID:MAXOUTPUT.

LOCAL body_g IS CONSTANT:G * SHIP:BODY:MASS/(SHIP:BODY:RADIUS * SHIP:BODY:RADIUS).

SET missionTimeOffset TO MISSIONTIME.		// Used to offset MISSIONTIME to account for time waiting on the pad

SET globalSteer TO SHIP:UP.							// Direction for cooked steering
SET globalThrottle TO 0.0.							// Throttle for auto throttle control

setLockedThrottle(TRUE).
setLockedSteering(TRUE).

CLEARSCREEN.

// The End key aborts the launch (see abortKeyPressed in library.ks). It is looked at while waiting for the launch window,
// during staging and on every pass of the main loop.
resetAbort().
PRINT "Press End to abort" AT (0, 0).

SAS OFF.
RCS OFF.
IF DEPLOYDRILLS DEPLOYDRILLS OFF.
LADDERS OFF.
ISRU OFF.

IF SHIP:BODY:ATM:EXISTS {
	IF PANELS PANELS OFF.
	IF RADIATORS RADIATORS OFF.
}

// when the periapsis gets above ground, set timewarp back to normal
WHEN PERIAPSIS > 0 AND physicsWarpPerm THEN {
	SET KUNIVERSE:timewarp:warp to 0.
}

LOCAL defaultYaw TO 0.

IF connectionToKSC() {
	IF EXISTS("0:Logs/pitchCalcs.csv") DELETEPATH("0:Logs/pitchCalcs.csv").
	IF connectionToKSC() LOG "Time,Mode,Stage,Mass (kg),Actual Pitch (deg),"+
	"Srf Prograde Pitch (deg),Orbit Prograde Pitch (deg),Pitch Value (deg),Horizontal Speed (m/s),"+
	"Current Accel (m/s^2),Centripital Accel (m/s^2),Altitude (m),"+
	"Local g (m/s^2),Vertical Accel Req'd (m/s^2),Required Pitch (deg),"+
	"Horizontal Accel Req'd (m/s^2),Horizontal Accel Available (m/s^2),"+
	"Vertical Speed (m/s),Default Yaw (deg),LAN (deg),SMA (m),Arg Pe (deg),"+
	"True Anomaly,e,Inclination (deg),Distance from Plane (m),"+
	"Speed to Plane (m/s),Accel Vertical (m/s^2),Accel Lateral (m/s^2),"+
	"Accel Down Range (m/s^2),Accel Ratio Horizontal,Mean Loop Pass (s),Longest Loop Pass (s)" TO "0:Logs/pitchCalcs.csv".
}

// whenever the mode changes, initialize things for the new mode.
ON mode {
	CLEARSCREEN.
	LOCAL modeX IS 45.

	PRINT "Mode: " + mode AT (modeX, 0).
	PRINT "Press End to abort" AT (0, 0).

	// Prelaunch - stage the LF engines
	IF mode = 0 {
		PRINT "Prelaunch    " AT (modeX, 1).
		PRINT "             " AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
	}

	// Liquid Fuel ramp up
	IF mode = 1 {
		PRINT "Engine Ramp  " AT (modeX, 1).
		PRINT "Until 85% T  " AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
	}

	// Vertical climb
	IF mode = 2 {
		PRINT "Vertical     " AT (modeX, 1).
		PRINT "maxAOA = " + ROUND(maxAOA, 2) AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
	}

	// Roll, continue climb
	IF mode = 3 {
		PRINT "Roll         " AT (modeX, 1).
		PRINT "             " AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
	}

	// Gravity turn
	IF mode = 4 {
		PRINT "Gravity Turn " AT (modeX, 1).
		PRINT "Start at " + ROUND(gravTurnStart) + "   " AT (modeX, 2).
		PRINT "End at " + ROUND(gravTurnEnd, 0) + " " AT (modeX, 3).
	}

	// Horizontal flight
	IF mode = 5 {
		PRINT "Horizontal   " AT (modeX, 1).
		PRINT "             " AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
	}

	// Maintain vertical speed
	IF mode = 6 {
		PRINT "V Speed      " AT (modeX, 1).
		PRINT "Setpoint = " + distanceToString(PITCH_PID:SETPOINT) + "   " AT (modeX, 2).
		PRINT "             " AT (modeX, 3).
		activateOmniAntennae().
	}

	RETURN TRUE.
}

LOCAL availableHorizontalAccel IS 0.
LOCAL accelRatiosHorizontal IS 0.
LOCAL centripitalAccel IS 0.
LOCAL local_g IS 0.
LOCAL requiredVerticalAccel IS 0.
LOCAL accelRatiosVertical IS 0.
LOCAL mu IS SHIP:BODY:MU.
// The normal of the target orbital plane. It is the opposite of the orbit normal that getOrbitPlaneNormal (libraryTransfer.ks)
// gives, so that it points the way that the plane distance and yaw calculations here expect.
LOCAL targetNormal IS -getOrbitPlaneNormal(SHIP:BODY, finalInclination, CHOOSE SHIP:ORBIT:LAN IF finalLAN = "Current" ELSE finalLAN).
LOCAL targetPlaneDistance IS 0.
LOCAL targetPlaneSpeed IS 0.

LOCAL actualAccel IS 0.
LOCAL accelVertical IS 0.
LOCAL accelLateral IS 0.
LOCAL accelDownRange IS 0.

// Steering, throttle and the PIDs are updated on every pass of the main loop. The slow work is split into three tasks that
// take turns, at most one in a pass, so that a pass is never held up by more than one of them:
//		"Refresh and stage" - refresh the ship information and stage if needed (from mode 4 on)
//		"Write logs" - write the log files
//		"Update display" - update the terminal display and the vectors
LOCAL slowTaskSpacing IS 0.1.		// s from the end of one slow task to the start of the next
// the order the slow tasks take turns in: each task, followed by the one that comes after it
LOCAL slowTaskAfter IS LEXICON("Refresh and stage", "Write logs",
	"Write logs", "Update display",
	"Update display", "Refresh and stage").
LOCAL nextSlowTask IS "Refresh and stage".
LOCAL nextSlowTaskTime IS 0.
// for the log, to see how fast the loop runs
LOCAL passCount IS 0.
LOCAL longestPass IS 0.
LOCAL lastPassTime IS 0.
LOCAL lastLogTime IS 0.

// Prelaunch - wait for launch window, then stage the LF engines
// Note that this is outside the main control loop because of the chance
// of the operator aborting the launch during the wait period.
IF mode = 0 {
	PRINT "Mode 0".
	GLOBAL abortLaunch IS FALSE.
	IF finalLAN <> "Current" {
		// without the window script there is no launch
		IF NOT runShipOrArchive("waitForLaunchWindow", finalInclination, finalLAN, FALSE) SET abortLaunch TO TRUE.
	}
	IF abortLaunch OR abortKeyPressed() {
		SET mode TO 10.
		SET endMessage TO "Launch aborted".
	} ELSE {
		WAIT 1.
		stageFunction(stagingShortWait, stagingNeedsLongWait(FALSE), FALSE, abortKeyPressed@).
		PRINT "Initial Stage!".
		SET mode TO 1.
	}
}

SET lastPassTime TO TIME:SECONDS.
SET lastLogTime TO TIME:SECONDS.

UNTIL mode > 6 {
	IF abortKeyPressed() BREAK.
	IF useYawPID AND NOT yawPos_PIDReset AND ABS(yawPos_PID:ERROR) < 1000 {
		yawPos_PID:RESET().
		SET yawPos_PIDReset TO TRUE.
	}
	SET passCount TO passCount + 1.
	SET longestPass TO MAX(longestPass, TIME:SECONDS - lastPassTime).
	SET lastPassTime TO TIME:SECONDS.
	SET defaultYaw TO yaw_for(-VCRS(targetNormal, SHIP:POSITION - BODY:POSITION)).
	SET centripitalAccel TO VXCL(SHIP:UP:VECTOR, SHIP:VELOCITY:ORBIT):SQRMAGNITUDE/(SHIP:POSITION - SHIP:BODY:POSITION):MAG.
	SET local_g TO mu/(SHIP:POSITION - SHIP:BODY:POSITION):SQRMAGNITUDE.
	SET requiredVerticalAccel TO local_g - centripitalAccel.
	IF (shipInfo["Current"]["Accel"] <> 0) SET accelRatiosVertical TO requiredVerticalAccel / shipInfo["Current"]["Accel"].
	IF accelRatiosVertical > SIN(85) SET accelRatiosVertical TO SIN(85).
	IF accelRatiosVertical < 0 SET accelRatiosVertical TO 0.
	IF shipInfo["Current"]["Accel"] > requiredVerticalAccel	{
		SET availableHorizontalAccel TO SQRT(shipInfo["Current"]["Accel"]*shipInfo["Current"]["Accel"] - requiredVerticalAccel*requiredVerticalAccel).
	} ELSE {
		SET availableHorizontalAccel TO 0.
	}
	IF (availableHorizontalAccel <> 0) {SET accelRatiosHorizontal TO yawSpeed_PID:OUTPUT / availableHorizontalAccel.}
	IF accelRatiosHorizontal > yawAuthority SET accelRatiosHorizontal TO yawAuthority.
	IF accelRatiosHorizontal < -yawAuthority SET accelRatiosHorizontal TO -yawAuthority.

	SET targetNormal TO -getOrbitPlaneNormal(SHIP:BODY, finalInclination, CHOOSE SHIP:ORBIT:LAN IF finalLAN = "Current" ELSE finalLAN).
	SET targetPlaneDistance TO targetNormal * (SHIP:POSITION - BODY:POSITION).
	SET targetPlaneSpeed TO targetNormal * VELOCITY:ORBIT.

	// run the next slow task, if it is time for one
	IF TIME:SECONDS >= nextSlowTaskTime {
		IF nextSlowTask = "Refresh and stage" AND mode >= 4 {
			updateShipInfoCurrent(FALSE).

			// Engine staging: drops spent boosters, stages and empty drop tanks (stageIfNeeded, library.ks)
			LOCAL stageReason IS stageIfNeeded(TRUE, TRUE, TRUE, abortKeyPressed@).
			IF abortRequested BREAK.		// aborted while staging
			IF stageReason <> "None" PRINT "Staging from " + stageReason.
		}
		IF nextSlowTask = "Write logs" AND connectionToKSC() {
			SET actualAccel TO shipInfo["Current"]["Accel"] * SHIP:FACING:VECTOR + (local_g - centripitalAccel) * (SHIP:POSITION - SHIP:BODY:POSITION):NORMALIZED.
			SET accelVertical TO actualAccel * UP:VECTOR.
			SET accelLateral TO actualAccel * targetNormal.
			SET accelDownRange TO actualAccel * -VCRS(targetNormal, UP:VECTOR):NORMALIZED.
			LOG MISSIONTIME + "," + mode + "," + (shipInfo["NumberOfStages"] - 1) + "," +
					SHIP:MASS*1000 + "," + (90 - vang(SHIP:UP:VECTOR, SHIP:FACING:FOREVECTOR)) + "," +
					(90 - vang(SHIP:UP:VECTOR, SHIP:VELOCITY:SURFACE)) + "," + (90 - vang(SHIP:UP:VECTOR, SHIP:VELOCITY:ORBIT)) + "," +
					pitchValue + "," +
					GROUNDSPEED + "," + shipInfo["Current"]["Accel"] + "," + centripitalAccel + "," +
					ALTITUDE + "," + local_g + "," + requiredVerticalAccel + "," +
					ARCSIN(accelRatiosVertical) + "," + yawSpeed_PID:OUTPUT + "," +
					availableHorizontalAccel + "," + VERTICALSPEED + "," + defaultYaw + "," +
					ORBIT:LAN + "," + ORBIT:SEMIMAJORAXIS + "," + ORBIT:ARGUMENTOFPERIAPSIS + "," +
					ORBIT:TRUEANOMALY + "," + ORBIT:ECCENTRICITY + "," + ORBIT:INCLINATION + "," +
					targetPlaneDistance + "," + targetPlaneSpeed + "," + accelVertical + "," +
					accelLateral + "," + accelDownRange + "," + accelRatiosHorizontal + "," +
					(TIME:SECONDS - lastLogTime) / MAX(passCount, 1) + "," + longestPass TO "0:Logs/pitchCalcs.csv".
			SET passCount TO 0.
			SET longestPass TO 0.
			SET lastLogTime TO TIME:SECONDS.
			IF useYawPID AND mode >= 4 {
				logPID(yawPos_PID, "0:Logs/yawPos_PID.csv", TRUE).
				logPID(yawSpeed_PID, "0:Logs/yawSpeed_PID.csv", TRUE).
			}
		}
		IF nextSlowTask = "Update display" {
			updateFacingVectors().
			engineInfo(0, 23, TRUE).
			IF mode >= 4 AND debug {
				PRINT "Ship Facing To North Vector: " + ROUND(normalizeAngle180(yaw_for(SHIP)), 3) + " deg      " AT (0, 4).
				IF (mode = 6) PRINT "Pitch Setpoint " + distanceToString( PITCH_PID:SETPOINT, 2) + "/s      " AT(0, 5).
				ELSE					 PRINT "Pitch Setpoint " + ROUND( PITCH_PID:SETPOINT, 2) + " deg      " AT(0, 5).
				PRINT "Prograde Pitch: " + ROUND(90 - vang(SHIP:UP:VECTOR, SHIP:VELOCITY:SURFACE), 2) + " deg    " AT (0, 6).
				PRINT "Vertical Speed: " + distanceToString(VERTICALSPEED, 2) + "/s    " AT (0, 7).
				PRINT "Facing Pitch: " + ROUND(90 - vang(SHIP:UP:VECTOR, SHIP:FACING:FOREVECTOR), 2) + "    " AT (0, 8).
				PRINT "Inclination: " + ROUND(SHIP:ORBIT:INCLINATION, 4) + " deg    " AT (0, 9).
				PRINT "Facing Yaw " + ROUND(yaw_for(SHIP), 2) + "    " AT (0, 10).
				PRINT "Default Yaw " + ROUND(defaultYaw, 3) + " deg" AT (0, 11).
				PRINT "Yaw Delta: " + ROUND(ARCSIN(accelRatiosHorizontal), 3) + " deg    " AT (0, 12).
				PRINT "Target Plane Distance: " + distanceToString(targetPlaneDistance, 3) + "    " AT (0, 13).
				PRINT "Target Plane Speed: " + distanceToString(targetPlaneSpeed, 3) + "/s    " AT (0, 14).
				PRINT "Target Plane Speed Setpoint: " + distanceToString(yawSpeed_PID:SETPOINT, 3) + "/s    " AT (0, 15).
				PRINT "Centripital Accel " + distanceToString(centripitalAccel, 4) + "/s^2     " AT (0, 16).
				PRINT "Local g Accel " + distanceToString(local_g, 4) + "/s^2     " AT (0, 17).
				PRINT "Current Accel " + ROUND(shipInfo["Current"]["Accel"]/body_g, 4) + " g's      " AT (0, 18).
				PRINT "Maximum Accel " + ROUND(shipInfo["Maximum"]["Accel"]/body_g, 4) + " g's      " AT (0, 19).
			}
			printPID(PITCH_PID, "Pitch PID", 45, 5).
			IF useYawPID {
				printPID(yawPos_PID, "Yaw Position PID", 0, 30).
				printPID(yawSpeed_PID, "Yaw Speed PID", 45, 30).
			} ELSE {
				PRINT "Yaw PIDs not being used" AT (0, 30).
			}
		}
		SET nextSlowTask TO slowTaskAfter[nextSlowTask].
		SET nextSlowTaskTime TO TIME:SECONDS + slowTaskSpacing.
	}

	// Engine ramp up
	IF mode = 1 {
		SET pitchValue TO 90.
		SET globalThrottle TO 1.0.
		// if the active engines have reached full thrust, stage and switch modes
		SET globalSteer TO HEADING(0, pitchValue).
		IF isLFFullThrust() {
			IF GEAR GEAR OFF.
			SET mode TO 2.
			stageFunction(stagingShortWait, stagingNeedsLongWait(FALSE), FALSE, abortKeyPressed@).
		}
	}

	// Vertical climb
	IF mode = 2 {
		SET pitchValue TO 90.
		SET globalSteer TO HEADING(0, pitchValue).
		IF ALT:RADAR > 100 {
			SET gravTurnStart TO ALTITUDE.

			// If there is no atmosphere on this body, start the grav turn more quickly
			IF NOT SHIP:BODY:ATM:EXISTS {
				PITCH_PID:RESET().
				SET mode TO 4.
			}
			ELSE SET mode TO 3.

			SET PITCH_PID:MAXOUTPUT TO maxAOA.
			SET PITCH_PID:MINOUTPUT TO -maxAOA.

			// When the atmosphere isn't really a concern anymore, let the PID have a little more freedom
			WHEN ((SHIP:BODY:ATM:EXISTS) AND (SHIP:BODY:ATM:ALTITUDEPRESSURE(ALTITUDE) < 0.05)) THEN {
				PRINT "Loosening PID!".
				SET PITCH_PID:MAXOUTPUT TO 15.
				SET PITCH_PID:MINOUTPUT TO -15.
			}

			// If allowed, set physics warp to the maximum value
			IF physicsWarpPerm {
				SET KUNIVERSE:timewarp:mode TO "PHYSICS".
				SET KUNIVERSE:timewarp:warp TO physicsWarpPerm.
			}
		}
	}

	// Roll, continue climb
	IF mode = 3 {
		SET pitchValue TO 90.
		SET globalSteer TO HEADING(defaultYaw,pitchValue).
		IF ALT:RADAR > 500 {
			SET mode TO 4.
		}
	}

	// there are several things that apply to all of the "in flight" modes
	IF (mode >= 4) {
		IF MISSIONTIME < maxGDelay SET maxGs TO maxGInitial.
		ELSE SET maxGs TO maxGFinal.

		// attempt at calculating the throttle to ensure maxGs acceleration at most
		// note that maxGs is relative to sea level on THIS BODY, not Earth/Kerbin.
		// desired throttle = (maxGs * body_g - accel from SRBs)/available accel from variable engines
		IF (shipInfo["Maximum"]["Variable"]["Accel"] <> 0) {
			SET globalThrottle TO ((maxGs*body_g - shipInfo["Current"]["Constant"]["Accel"]) / shipInfo["Maximum"]["Variable"]["Accel"]).
		} ELSE SET globalThrottle TO 1.0.
		// The lowest throttle is the highest minimum throttle of the engines that can be throttled, and at least burnThrottleFloor (5 %, library.ks). The engines
		// that cannot be throttled are left out: their thrust does not depend on the throttle, and it is already counted above.
		// With no engine that can be throttled, there is no variable thrust, and the throttle was set to full.
		LOCAL throttleFloor IS burnThrottleFloor.
		FOR engineEntry IN shipInfo["CurrentStage"]["EngineData"] {
			IF engineEntry["Throttleable"] AND engineEntry["MinThrottle"] > throttleFloor SET throttleFloor TO engineEntry["MinThrottle"].
		}
		SET globalThrottle TO MIN( MAX( globalThrottle, throttleFloor), 1.0).

		IF useYawPID {
			SET yawSpeed_PID:SETPOINT TO yawPos_PID:UPDATE(TIME:SECONDS, targetPlaneDistance).
			yawSpeed_PID:UPDATE(TIME:SECONDS, targetPlaneSpeed).
			SET yawValue TO ARCSIN(accelRatiosHorizontal).
		} ELSE {
			SET yawValue TO 0.
		}

		// Gravity turn
		// Note that this gravity turn uses a PID to maintain the prograde vector at the correct pitch
		IF mode = 4 {
			// note that this has hardcoded initial and end angles (90 and 10 degrees).
			SET PITCH_PID:SETPOINT TO gravityTurn(gravTurnStart, gravTurnEnd, 90, 10, gravTurnExponent).
			SET pitchValue TO PITCH_PID:SETPOINT + PITCH_PID:UPDATE( TIME:SECONDS, 90 - vang(SHIP:UP:VECTOR, SHIP:VELOCITY:SURFACE)).
			IF pitchValue < 0 SET pitchValue TO 0.
			IF pitchValue > 90 SET pitchValue TO 90.

			// Steer along the heading of the target plane, corrected by the yaw value
			SET globalSteer TO HEADING(defaultYaw + yawValue, pitchValue).
			// when the gravity turn is done, start burning strictly horizontal and let the vertical speed drop
			IF ALTITUDE > gravTurnEnd {
				SET mode TO 5.
			}
		}

		// Horizontal flight
		IF mode = 5 {
			SET pitchValue TO 0.0.
			// This needs to be updated every scan to keep the pitch at 0 as the craft moves around the planet
			SET globalSteer TO HEADING(defaultYaw + yawValue, pitchValue).

			// when vertical speed is within one second of falling below zero, start controlling pitch to maintain 0 vertical speed
			IF VERTICALSPEED < local_g {
				PITCH_PID:RESET().
				SET PITCH_PID:MAXOUTPUT TO 5.
				SET PITCH_PID:MINOUTPUT TO -5.
				SET mode to 6.
			}
		}

		// Maintain vertical speed
		IF mode = 6 {
			IF SHIP:BODY:ATM:EXISTS {
				IF (ALTITUDE > SHIP:BODY:ATM:HEIGHT + 10000) SET PITCH_PID:SETPOINT TO 0.
				ELSE IF (ALTITUDE > SHIP:BODY:ATM:HEIGHT + 5000) SET PITCH_PID:SETPOINT TO (SHIP:BODY:ATM:HEIGHT + 5000 - ALTITUDE) / 500.0.
				ELSE SET PITCH_PID:SETPOINT TO (SHIP:BODY:ATM:HEIGHT + 5000 - ALTITUDE) / 250.0.
			} ELSE {
				SET PITCH_PID:SETPOINT TO 0.
			}
			SET PITCH_PID:KD TO MAX(4.0 * (1 - GROUNDSPEED/ABS(SQRT(BODY:MU/(ALTITUDE + BODY:RADIUS)))), 0.0).
			SET pitchValue TO MIN(80, ARCSIN(accelRatiosVertical) + PITCH_PID:UPDATE( TIME:SECONDS, VERTICALSPEED)).
			SET globalSteer TO HEADING(defaultYaw + yawValue, pitchValue).
		}

		// when any of the following conditions are met, kill the engine and stop the program
		// current horizontal orbital speed is greater than the orbital speed for a circular orbit at this altitude
		// periapsis is within 1 km of current altitude (burn is complete)
		// apoapsis is greater than 10 minutes away AND periapsis is greater than 10 minutes away
		//		AND altitude is greater than end altitiude AND vertical speed is positive
		//		AND periapsis is above ground
		IF (VXCL(SHIP:UP:VECTOR, SHIP:VELOCITY:ORBIT):SQRMAGNITUDE*0.999 > MU/(SHIP:POSITION - SHIP:BODY:POSITION):MAG) {
			SET endMessage TO "Final orbital velocity met".
			SET mode TO 7.
		}
		IF (PERIAPSIS > ALTITUDE - 1000) {
			SET endMessage TO "Peri > Alt - 1km".
			SET mode TO 7.
		}
		IF (ETA:APOAPSIS > 10*60 AND ETA:PERIAPSIS > 10*60 AND ALTITUDE > gravTurnEnd AND VERTICALSPEED > 0 AND PERIAPSIS > 0) {
			SET endMessage TO "Complicated exit".
			SET mode to 7.
		}
	}
	WAIT 0.
}

IF abortRequested OR abortLaunch {
	// An abort (the End key, or aborting at the launch window) ends all automatic control of the ship: steering, throttle
	// and time warp are released (endScript, in loop.ks), which also cuts the throttle. This is the same in every universe.
	endScript().
	SET dontKillAfterScript TO FALSE.
	SET abortRequested TO TRUE.		// endScript clears it, and a script that ran this one has to be able to see it
	SET loopMessage TO "Launch aborted".
} ELSE {
	// Outside of stock the controls are kept after the script ends, so that an engine that may only be able to ignite once
	// stays lit. In stock, loop releases them, which cuts the throttle.
	SET dontKillAfterScript TO NOT isStock().
	SET loopMessage TO endMessage.
	activateOmniAntennae().

	// Read how fast the ship can turn now that the launch is over, and set the steering manager's stopping time from it.
	// This is only done in stock: it can only be read with the engines off, and outside of stock the engine is left lit, because it may
	// only be able to ignite once. On the ground (a launch that never started) nothing is read.
	IF isStock() {
		SET globalThrottle TO 0.
		SET KUNIVERSE:TIMEWARP:WARP TO 0.
		WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED AND THROTTLE = 0.
		WAIT 1.		// let the thrust die away
		refreshRotationAccel().
	}
}
