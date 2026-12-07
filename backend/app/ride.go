package main

import (
	"encoding/json"
	"math"
	"time"
)

type sample struct {
	Lat     float64
	Lon     float64
	Time    time.Time
	Segment int
}
type rideInput struct {
	Client string    `json:"client_id"`
	Start  time.Time `json:"started_at"`
	End    time.Time `json:"ended_at"`
	Route  *string   `json:"route_id"`
	Track  []sample
}

func rideMetrics(r rideInput) (float64, int64, error) {
	if r.Start.IsZero() || r.End.Before(r.Start) || len(r.Track) < 2 {
		return 0, 0, invalid()
	}
	meters, seconds := 0.0, 0.0
	for i, p := range r.Track {
		if math.Abs(p.Lat) > 90 || math.Abs(p.Lon) > 180 || p.Time.Before(r.Start) || p.Time.After(r.End) || p.Segment < 0 {
			return 0, 0, invalid()
		}
		if i == 0 {
			continue
		}
		prev := r.Track[i-1]
		dt := p.Time.Sub(prev.Time).Seconds()
		if dt <= 0 || p.Segment < prev.Segment {
			return 0, 0, invalid()
		}
		if p.Segment != prev.Segment {
			continue
		}
		rad := math.Pi / 180
		dlat := (p.Lat - prev.Lat) * rad / 2
		dlon := (p.Lon - prev.Lon) * rad / 2
		h := math.Pow(math.Sin(dlat), 2) + math.Cos(p.Lat*rad)*math.Cos(prev.Lat*rad)*math.Pow(math.Sin(dlon), 2)
		meters += 12742000 * math.Asin(math.Sqrt(math.Min(1, h)))
		seconds += dt
	}
	return meters, int64(math.Round(seconds)), nil
}

const rideView = "select jsonb_strip_nulls(to_jsonb(t)-array['user_id','client_id','payload'] || jsonb_build_object('average_speed_mps',case when duration_s>0 then distance_m/duration_s else 0 end)) from app.rides t where user_id=$1 and id=$2"

func (r request) storeRide() (any, error) {
	var in rideInput
	if e := json.Unmarshal(r.body, &in); e != nil {
		return nil, invalid()
	}
	distance, secs, e := rideMetrics(in)
	if e != nil {
		return nil, e
	}
	if in.Route != nil {
		if e = r.routeAccess(*in.Route); e != nil {
			return nil, e
		}
	}
	var id string
	e = r.tx.QueryRow(r.Context, `insert into app.rides(user_id,client_id,started_at,ended_at,route_id,track,distance_m,duration_s,payload)
 values($1,$2,$3,$4,$5,$6::jsonb->'track',$7,$8,$6)
 on conflict(user_id,client_id) do update set client_id=excluded.client_id where app.rides.payload=excluded.payload returning id`,
		r.user, in.Client, in.Start, in.End, in.Route, r.body, distance, secs).Scan(&id)
	if e != nil {
		return nil, replayError(e)
	}
	return r.one(rideView, r.user, id)
}
