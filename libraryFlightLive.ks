@LAZYGLOBAL OFF.
// libraryFlightLive.ks - what a script that flies the ship needs to read and command, shared by launchUPFG and any later one
// (a landing, for one). Functions only: loop loads it (it is a critical file). Needs library.ks (isShipEngine, g_0).
//		the fixed axes			flightAxes, flightToFixed, flightToRaw
//		the engines and steering	flightEngines, flightThrottle, flightAttitude, flightLitEngines
//		the model of the ship	flightLiveModel, flightLiveUpdate (they use libraryVehicle.ks)
//		the terminal			screenNumber, screenClock, screenLine, screenPair, screenRoll, screenAngles, screenWrap, screenEventLines
// A script reads what the ship is doing with these and decides for itself what to do about it.

// Vectors that are kept from one moment to another are held along axes that stay put among the stars, because the axes of
// the game turn with the body low down. The axes have to be read in the same physics tick as the vectors converted.
GLOBAL flightAxisX IS V(1, 0, 0).
GLOBAL flightAxisY IS V(0, 1, 0).
GLOBAL flightAxisZ IS V(0, 0, 1).

FUNCTION flightAxes {
	SET flightAxisY TO SHIP:BODY:ANGULARVEL:NORMALIZED.
	SET flightAxisX TO VXCL(flightAxisY, SOLARPRIMEVECTOR):NORMALIZED.
	SET flightAxisZ TO VCRS(flightAxisX, flightAxisY).
}

FUNCTION flightToFixed {
	PARAMETER rawVector.
	RETURN V(VDOT(rawVector, flightAxisX), VDOT(rawVector, flightAxisY), VDOT(rawVector, flightAxisZ)).
}

FUNCTION flightToRaw {
	PARAMETER fixedVector.
	RETURN flightAxisX * fixedVector:X + flightAxisY * fixedVector:Y + flightAxisZ * fixedVector:Z.
}
// The thrust of the engines that are burning. "Variable" is the most that those with a throttle can give now and "Fixed"
// what the others give (both N), "Total" what all of them give now, "MinThrottle" the highest lowest throttle among
// those with a throttle (fraction), "Lit" their number, and "Flow" what they burn now (kg/s)
FUNCTION flightEngines {
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	LOCAL variableThrust IS 0.
	LOCAL fixedThrust IS 0.
	LOCAL totalThrust IS 0.
	LOCAL lowestThrottle IS 0.
	LOCAL litCount IS 0.
	LOCAL totalFlow IS 0.
	FOR oneEngine IN engineList {
		IF oneEngine:IGNITION AND NOT oneEngine:FLAMEOUT {
			IF isShipEngine(oneEngine) {
				SET litCount TO litCount + 1.
				SET totalThrust TO totalThrust + oneEngine:THRUST * 1000.
				SET totalFlow TO totalFlow + oneEngine:MASSFLOW * 1000.
				IF oneEngine:THROTTLELOCK SET fixedThrust TO fixedThrust + oneEngine:THRUST * 1000.
				ELSE {
					SET variableThrust TO variableThrust + oneEngine:AVAILABLETHRUST * 1000.
					SET lowestThrottle TO MAX(lowestThrottle, oneEngine:MINTHROTTLE).
				}
			}
		}
	}
	RETURN LEXICON("Variable", variableThrust, "Fixed", fixedThrust, "Total", totalThrust, "MinThrottle", lowestThrottle,
		"Lit", litCount, "Flow", totalFlow).
}

// The throttle for the g limit. Drag works against the thrust, so the thrust may be that much above the limit on what is
// felt. A throttle of 0 to 1 runs from the lowest thrust of an engine to its highest, and it is never closed here.
FUNCTION flightThrottle {
	PARAMETER engineData, dragForce, gLimit.
	IF engineData["Variable"] <= 0 OR engineData["MinThrottle"] >= 0.999 RETURN 1.
	LOCAL wanted IS (gLimit * g_0 * SHIP:MASS * 1000 + dragForce - engineData["Fixed"]) / engineData["Variable"].
	LOCAL share IS MAX(MAX(burnThrottleFloor, engineData["MinThrottle"]), MIN(1, wanted)).
	RETURN MAX(0.01, MIN(1, (share - engineData["MinThrottle"]) / (1 - engineData["MinThrottle"]))).
}

// the engines of the ship that are lit and have not flamed out, for vehicleBuildFor
FUNCTION flightLitEngines {
	LOCAL engineList IS LIST().
	LIST ENGINES IN engineList.
	LOCAL litList IS LIST().
	FOR oneEngine IN engineList {
		IF oneEngine:IGNITION AND NOT oneEngine:FLAMEOUT litList:ADD(oneEngine).
	}
	RETURN litList.
}

// The model of the ship as it is now, for guidance or a prediction: a flight state (vehicleNewState) at this moment, for a vehicle
// that has been built from the ship as it is (vehicleBuildFor). Positions and velocities are along the fixed axes. The clock is
// read in the same physics tick as they are: s since liftoffTime, a game time (the liftoff, or the start of whatever is flown).
// startStage is the stage number that the state starts from (what the vehicle was built with: the stage that left the pad for a
// launch). Engines that a coming staging will light are marked to light at igniteAt, a game time (-1 for none)
FUNCTION flightLiveModel {
	PARAMETER vehicle, startStage, igniteAt, liftoffTime.
	WAIT 0.
	flightAxes().
	LOCAL clusters IS vehicle["Clusters"].
	LOCAL model IS vehicleNewState(vehicle, flightToFixed(-SHIP:BODY:POSITION), flightToFixed(SHIP:VELOCITY:ORBIT), startStage).
	SET model["Clock"] TO TIME:SECONDS - liftoffTime.
	SET model["StageNumber"] TO STAGE:NUMBER.
	IF igniteAt >= 0 {
		LOCAL nextIgnition IS -1.
		LOCAL clusterIndex IS 0.
		UNTIL clusterIndex >= clusters:LENGTH {
			IF NOT model["Lit"][clusterIndex] AND clusters[clusterIndex]["Ignition"] < STAGE:NUMBER AND clusters[clusterIndex]["Ignition"] > nextIgnition SET nextIgnition TO clusters[clusterIndex]["Ignition"].
			SET clusterIndex TO clusterIndex + 1.
		}
		SET clusterIndex TO 0.
		UNTIL clusterIndex >= clusters:LENGTH {
			IF nextIgnition >= 0 AND clusters[clusterIndex]["Ignition"] = nextIgnition {
				SET model["Lit"][clusterIndex] TO TRUE.
				SET model["StartAt"][clusterIndex] TO igniteAt - liftoffTime.
			}
			SET clusterIndex TO clusterIndex + 1.
		}
		IF nextIgnition >= 0 SET model["StageNumber"] TO nextIgnition.
	}
	RETURN model.
}

// Brings a model that flightLiveModel made up to date: the position, velocity and clock are read from the ship, stagings that
// have happened are made in the model, and the propellant used since lastMass (kg, the ship's mass when the model was last brought
// up to date) comes out of the tanks that are being drawn from, at throttleShare of full thrust. Returns a lexicon of "Position"
// and "Velocity" (fixed axes), "Mass" (kg, now) and "Now" (game time)
FUNCTION flightLiveUpdate {
	PARAMETER vehicle, model, lastMass, liftoffTime, throttleShare.
	WAIT 0.
	flightAxes().
	LOCAL shipPosition IS flightToFixed(-SHIP:BODY:POSITION).
	LOCAL shipVelocity IS flightToFixed(SHIP:VELOCITY:ORBIT).
	LOCAL massNow IS SHIP:MASS * 1000.
	LOCAL now IS TIME:SECONDS.
	SET model["Clock"] TO now - liftoffTime.
	SET model["Position"] TO shipPosition.
	SET model["Velocity"] TO shipVelocity.
	vehicleStaging(vehicle, model).
	LOCAL drawRate IS vehicleDrawRates(vehicleEngines(vehicle, model, 0, FALSE), throttleShare).
	LOCAL totalRate IS 0.
	FOR tankIndex IN drawRate:KEYS SET totalRate TO totalRate + drawRate[tankIndex].
	LOCAL massUsed IS MAX(0, lastMass - massNow).
	IF totalRate > 0 {
		FOR tankIndex IN drawRate:KEYS SET model["Fuel"][tankIndex] TO MAX(0, model["Fuel"][tankIndex] - massUsed * drawRate[tankIndex] / totalRate).
	}
	RETURN LEXICON("Position", shipPosition, "Velocity", shipVelocity, "Mass", massNow, "Now", now).
}
// The attitude that points along a direction, rolled so that the top of the ship is as near to up as it can be. Close to
// straight up every roll is about as near as any other, so the top trails the kick there, as it does in the climb. Close
// to straight down the top is left where it is, so that the ship does not swing round as it points past the vertical.
FUNCTION flightAttitude {
	PARAMETER aimRaw, upDir, trailingDir.
	LOCAL fromUp IS VANG(aimRaw, upDir).
	LOCAL topWanted IS upDir.
	IF fromUp < 5 SET topWanted TO trailingDir.
	ELSE IF fromUp > 175 SET topWanted TO SHIP:FACING:TOPVECTOR.
	RETURN LOOKDIRUP(aimRaw, topWanted).
}

// ---------------------------------------------------------------- the terminal
// A number as text with the given number of decimals, padded on the left to the given width
FUNCTION screenNumber {
	PARAMETER numberValue, decimals, columnWidth.
	LOCAL shownValue IS numberValue.
	IF ABS(shownValue) < 0.5 * 10 ^ (-decimals) SET shownValue TO 0.
	LOCAL numberText IS "" + ROUND(shownValue, decimals).
	IF decimals > 0 {
		LOCAL pointAt IS numberText:FIND(".").
		IF pointAt < 0 {
			SET numberText TO numberText + ".".
			SET pointAt TO numberText:LENGTH - 1.
		}
		UNTIL numberText:LENGTH - pointAt - 1 >= decimals SET numberText TO numberText + "0".
	}
	RETURN numberText:PADLEFT(columnWidth).
}

// A time in seconds as minutes and seconds
FUNCTION screenClock {
	PARAMETER secondsValue.
	LOCAL wholeSeconds IS FLOOR(ABS(secondsValue)).
	LOCAL minutesPart IS FLOOR(wholeSeconds / 60).
	LOCAL secondsText IS ("" + (wholeSeconds - 60 * minutesPart)):PADLEFT(2):REPLACE(" ", "0").
	LOCAL clockText IS minutesPart + ":" + secondsText.
	IF secondsValue < 0 RETURN "-" + clockText.
	RETURN clockText.
}

// A label and its value, as one line of a column
FUNCTION screenLine {
	PARAMETER lineLabel, lineValue.
	RETURN (" " + lineLabel):PADRIGHT(18) + lineValue.
}

// The two columns of a row of the screen, each 40 characters wide
FUNCTION screenPair {
	PARAMETER leftText, rightText.
	IF leftText:LENGTH > 39 SET leftText TO leftText:SUBSTRING(0, 39).
	RETURN leftText:PADRIGHT(40) + rightText.
}

// The roll of a ship that points along pointDir with its top toward shipTop, in degrees: the angle from the top that
// flightAttitude asks for, which is up (or trailingDir if the ship points nearly along up) and is therefore 0 when the
// roll is as commanded
FUNCTION screenRoll {
	PARAMETER pointDir, shipTop, upDir, trailingDir.
	LOCAL referenceDir IS upDir.
	LOCAL fromUp IS VANG(pointDir, upDir).
	IF fromUp < 5 OR fromUp > 175 SET referenceDir TO trailingDir.
	LOCAL referenceFlat IS VXCL(pointDir, referenceDir):NORMALIZED.
	LOCAL topFlat IS VXCL(pointDir, shipTop):NORMALIZED.
	RETURN ARCTAN2(VDOT(pointDir, VCRS(referenceFlat, topFlat)), VDOT(referenceFlat, topFlat)).
}

// A row of the attitude table: the label, then what it is now, what it is to be and the difference. Without a known value
// there is a dash
FUNCTION screenAngles {
	PARAMETER angleLabel, angleNow, wantedShown, differenceShown, valueKnown.
	LOCAL angleRow IS (" " + angleLabel):PADRIGHT(15).
	IF NOT valueKnown RETURN angleRow + "-":PADLEFT(8).
	RETURN angleRow + screenNumber(angleNow, 1, 8) + screenNumber(wantedShown, 1, 8) + screenNumber(differenceShown, 1, 8).
}

// A text broken into lines of at most lineWidth characters (at least 20), at spaces where there are any. The lines after the
// first are indented
FUNCTION screenWrap {
	PARAMETER wrapText, lineWidth.
	LOCAL wrapped IS LIST().
	LOCAL leftOver IS wrapText.
	UNTIL leftOver:LENGTH <= lineWidth {
		LOCAL cutAt IS leftOver:SUBSTRING(0, lineWidth):FINDLAST(" ").
		LOCAL restFrom IS cutAt + 1.
		IF cutAt < lineWidth / 2 {
			SET cutAt TO lineWidth.
			SET restFrom TO lineWidth.
		}
		wrapped:ADD(leftOver:SUBSTRING(0, cutAt)).
		SET leftOver TO "  " + leftOver:SUBSTRING(restFrom, leftOver:LENGTH - restFrom).
	}
	wrapped:ADD(leftOver).
	RETURN wrapped.
}

// The newest of the events, wrapped, as many lines as fit in roomRows
FUNCTION screenEventLines {
	PARAMETER eventList, roomRows, lineWidth.
	LOCAL newestFirst IS LIST().
	LOCAL eventIndex IS eventList:LENGTH - 1.
	UNTIL eventIndex < 0 OR newestFirst:LENGTH >= roomRows {
		LOCAL pieces IS screenWrap(eventList[eventIndex], lineWidth).
		LOCAL pieceIndex IS pieces:LENGTH - 1.
		UNTIL pieceIndex < 0 {
			newestFirst:ADD(pieces[pieceIndex]).
			SET pieceIndex TO pieceIndex - 1.
		}
		SET eventIndex TO eventIndex - 1.
	}
	LOCAL shownLines IS LIST().
	LOCAL lineIndex IS MIN(newestFirst:LENGTH, roomRows) - 1.
	UNTIL lineIndex < 0 {
		shownLines:ADD(newestFirst[lineIndex]).
		SET lineIndex TO lineIndex - 1.
	}
	RETURN shownLines.
}
