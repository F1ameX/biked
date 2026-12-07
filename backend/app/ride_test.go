package main

import (
	"testing"
	"time"
)

func TestNoDistanceOverPause(t *testing.T) {
	start := time.Now()
	input := rideInput{Start: start, End: start.Add(time.Minute), Track: []sample{
		{Lat: 55, Lon: 80, Time: start}, {Lat: 55.001, Lon: 80, Time: start.Add(time.Second)}, {Lat: 57, Lon: 80, Time: start.Add(30 * time.Second), Segment: 1},
	}}
	d, s, e := rideMetrics(input)
	if e != nil || d < 110 || d > 112 || s != 1 {
		t.Fatalf("distance %f; time %d; error %v", d, s, e)
	}
	input.Track[1].Time = start
	if _, _, e = rideMetrics(input); e == nil {
		t.Fatal("duplicate timestamps accepted")
	}
}
