package main

import "testing"

func TestDecodeValhallaPolyline6(t *testing.T) {
	// Three samples with positive and negative deltas in both axes.
	points, err := decodeRouteShape("_{|{gB_g{k{CgiA~oRt{A_qo]")
	if err != nil {
		t.Fatal(err)
	}
	want := []point{{55, 82}, {55.001188, 81.99}, {54.999705, 82.49}}
	if len(points) != len(want) {
		t.Fatalf("got %v, want %v", points, want)
	}
	for i, p := range points {
		if p != want[i] {
			t.Fatalf("point %d: got %v, want %v", i, p, want[i])
		}
	}
	if _, err := decodeRouteShape("_"); err == nil {
		t.Fatal("truncated geometry accepted")
	}
}
