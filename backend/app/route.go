package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"github.com/jackc/pgx/v5"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
)

func replayError(e error) error {
	if errors.Is(e, pgx.ErrNoRows) {
		return problem{409, "CLIENT_ID_CONFLICT"}
	}
	return e
}

type point struct {
	Lat float64 `json:"lat"`
	Lon float64 `json:"lon"`
}
type routeInput struct {
	Waypoints                                  []point
	BikeType                                   string `json:"bike_type"`
	Title, Description, Difficulty, Visibility string
}

const routeProjection = `select jsonb_strip_nulls(to_jsonb(t)-'owner_id' || jsonb_build_object('author_id',owner_id,'saved',exists(select from app.saved_routes s where s.route_id=t.id and s.user_id=$1))) from app.routes t where app.can_view($1,owner_id,visibility)`

func (r request) routeAccess(id string) error {
	var found int
	return r.tx.QueryRow(r.Context, "select 1 from app.routes where id=$2 and app.can_view($1,owner_id,visibility)", r.user, id).Scan(&found)
}
func (r request) remoteJSON(endpoint string, v any) error {
	req, e := http.NewRequestWithContext(r.Context, "GET", endpoint, nil)
	if e != nil {
		return e
	}
	req.Header.Set("User-Agent", "Biked/1.0")
	resp, e := http.DefaultClient.Do(req)
	if e != nil {
		return e
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return problem{503, "ROUTING_UNAVAILABLE"}
	}
	return json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(v)
}

// decodeRouteShape decodes the default six-digit Valhalla route geometry.
func decodeRouteShape(shape string) ([]point, error) {
	var line []point
	index := 0
	delta := func() (int64, bool) {
		var code int64
		for shift := uint(0); shift <= 30 && index < len(shape); shift += 5 {
			char := shape[index]
			index++
			if char < 63 || char > 126 {
				return 0, false
			}
			value := int64(char - 63)
			code |= (value & 31) << shift
			if value < 32 {
				if code&1 != 0 {
					return ^(code >> 1), true
				}
				return code >> 1, true
			}
		}
		return 0, false
	}
	var lat, lon int64
	for index < len(shape) {
		dLat, okLat := delta()
		dLon, okLon := delta()
		lat, lon = lat+dLat, lon+dLon
		if !okLat || !okLon || lat < -90e6 || lat > 90e6 || lon < -180e6 || lon > 180e6 {
			return nil, problem{503, "INVALID_ROUTE_GEOMETRY"}
		}
		p := point{float64(lat) / 1e6, float64(lon) / 1e6}
		if len(line) == 0 || line[len(line)-1] != p {
			line = append(line, p)
		}
	}
	return line, nil
}

// Valhalla returns the routed geometry as an encoded polyline and the trip summary in km and seconds.
// Elevation is calculated from the height service for the actual road geometry.
func (r request) plan(in routeInput) (any, error) {
	base := strings.TrimRight(os.Getenv("VALHALLA_URL"), "/")
	if base == "" {
		return nil, problem{503, "ROUTING_UNAVAILABLE"}
	}
	if len(in.Waypoints) < 2 || len(in.Waypoints) > 128 {
		return nil, invalid()
	}
	body := map[string]any{"locations": in.Waypoints, "costing": "bicycle", "units": "kilometers", "costing_options": map[string]any{"bicycle": map[string]string{"bicycle_type": in.BikeType}}}
	raw, _ := json.Marshal(body)
	var output struct {
		Trip struct {
			Legs []struct {
				Shape string
			}
			Summary struct{ Length, Time float64 }
		}
	}
	if e := r.remoteJSON(base+"/route?json="+url.QueryEscape(string(raw)), &output); e != nil {
		return nil, e
	}
	line := []point{}
	for _, leg := range output.Trip.Legs {
		points, err := decodeRouteShape(leg.Shape)
		if err != nil {
			return nil, err
		}
		if len(line) > 0 && len(points) > 0 && line[len(line)-1] == points[0] {
			points = points[1:]
		}
		line = append(line, points...)
	}
	if len(line) < 2 {
		return nil, problem{422, "NO_ROUTE"}
	}
	// Use POST for long shapes to avoid limits on URL length.
	raw, _ = json.Marshal(map[string]any{"shape": line})
	req, e := http.NewRequestWithContext(r.Context, "POST", base+"/height", strings.NewReader(string(raw)))
	if e != nil {
		return nil, e
	}
	req.Header.Set("Content-Type", "application/json")
	resp, e := http.DefaultClient.Do(req)
	if e != nil {
		return nil, e
	}
	defer resp.Body.Close()
	var elev struct{ Height []*float64 }
	if resp.StatusCode != 200 || json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&elev) != nil || len(elev.Height) != len(line) {
		return nil, problem{503, "ELEVATION_UNAVAILABLE"}
	}
	ascent := 0.
	for i, h := range elev.Height {
		if h == nil {
			return nil, problem{503, "ELEVATION_UNAVAILABLE"}
		}
		if i > 0 && *h > *elev.Height[i-1] {
			ascent += *h - *elev.Height[i-1]
		}
	}
	return map[string]any{"waypoints": in.Waypoints, "line": line, "distance_m": output.Trip.Summary.Length * 1000, "duration_s": int(output.Trip.Summary.Time), "ascent_m": ascent}, nil
}
func (r request) routes() (any, error) {
	switch r.op {
	case "getRoutesById":
		return r.one(routeProjection+" and t.id=$2", r.user, r.id)
	case "getRoutes":
		cond := ""
		args := []any{r.user}
		add := func(sql string, val any) { args = append(args, val); cond += " and " + fmt.Sprintf(sql, len(args)) }
		switch r.query.Get("scope") {
		case "community":
			cond += " and owner_id<>$1 and visibility='public'"
		case "mine":
			cond += " and (owner_id=$1 or exists(select from app.saved_routes s where s.user_id=$1 and s.route_id=t.id))"
		}
		for key, column := range map[string]string{"difficulty": "difficulty", "bike_type": "bike_type"} {
			if v := r.query.Get(key); v != "" {
				add(column+"=$%d", v)
			}
		}
		if q := r.query.Get("q"); q != "" {
			add("title ilike '%%'||$%d||'%%'", q)
		}
		for _, field := range []string{"distance_m", "duration_s"} {
			min, max := r.query.Get("min_"+field), r.query.Get("max_"+field)
			lo, _ := strconv.ParseFloat(min, 64)
			hi, _ := strconv.ParseFloat(max, 64)
			if min != "" && max != "" && lo > hi {
				return nil, invalid()
			}
			if min != "" {
				add("(plan->>'"+field+"')::float8 >= $%d", lo)
			}
			if max != "" {
				add("(plan->>'"+field+"')::float8 <= $%d", hi)
			}
		}
		if box := r.query.Get("bbox"); box != "" {
			v := strings.Split(box, ",")
			if len(v) != 4 {
				return nil, invalid()
			}
			b := make([]float64, 4)
			for i, a := range v {
				n, e := strconv.ParseFloat(a, 64)
				if e != nil {
					return nil, invalid()
				}
				b[i] = n
			}
			if b[0] > b[2] || b[1] > b[3] || b[0] < -180 || b[2] > 180 || b[1] < -90 || b[3] > 90 {
				return nil, invalid()
			}
			args = append(args, b)
			k := len(args)
			cond += fmt.Sprintf(" and exists(select from jsonb_array_elements(plan->'line') p where (p->>'lon')::float8 between ($%[1]d::float8[])[1] and ($%[1]d::float8[])[3] and (p->>'lat')::float8 between ($%[1]d::float8[])[2] and ($%[1]d::float8[])[4])", k)
		}
		return r.page(routeProjection+cond+" order by t.id", args...)
	case "deleteRoutesById":
		return nil, r.changed("delete from app.routes where id=$1 and owner_id=$2", r.id, r.user)
	case "putMeSavedRoutesById":
		if e := r.routeAccess(r.id); e != nil {
			return nil, e
		}
		return nil, r.exec("insert into app.saved_routes values($1,$2) on conflict do nothing", r.user, r.id)
	case "deleteMeSavedRoutesById":
		return nil, r.exec("delete from app.saved_routes where user_id=$1 and route_id=$2", r.user, r.id)
	case "getPlaces":
		base := os.Getenv("GEOCODER_URL")
		if base == "" {
			return nil, problem{503, "GEOCODER_UNAVAILABLE"}
		}
		q := r.query.Get("q")
		if strings.TrimSpace(q) == "" {
			return nil, invalid()
		}
		var result []struct {
			Label    string `json:"display_name"`
			Lat, Lon string
		}
		if e := r.remoteJSON(strings.TrimRight(base, "/")+"/search?format=jsonv2&q="+url.QueryEscape(q), &result); e != nil {
			return nil, e
		}
		items := []any{}
		for _, v := range result {
			lat, e := strconv.ParseFloat(v.Lat, 64)
			if e != nil {
				return nil, e
			}
			lon, e := strconv.ParseFloat(v.Lon, 64)
			if e != nil {
				return nil, e
			}
			items = append(items, map[string]any{"label": v.Label, "point": point{lat, lon}})
		}
		return map[string]any{"items": items}, nil
	}
	if r.id != "" {
		if e := r.routeAccess(r.id); e != nil {
			return nil, e
		}
	}
	var input routeInput
	if json.Unmarshal(r.body, &input) != nil {
		return nil, invalid()
	}
	if r.op == "postRoutesByIdCopies" {
		input.Visibility = "private"
	}
	plan, e := r.plan(input)
	if e != nil || r.op == "postRoutesPreview" {
		return plan, e
	}
	raw, _ := json.Marshal(plan)
	var id string
	if r.op == "putRoutesById" {
		id = r.id
		e = r.changed("update app.routes set title=$3,description=$4,bike_type=$5,difficulty=$6,visibility=$7,plan=$8 where id=$1 and owner_id=$2", id, r.user, input.Title, input.Description, input.BikeType, input.Difficulty, input.Visibility, raw)
	} else {
		e = r.tx.QueryRow(r.Context, "insert into app.routes(owner_id,title,description,bike_type,difficulty,visibility,plan) values($1,$2,$3,$4,$5,$6,$7) returning id", r.user, input.Title, input.Description, input.BikeType, input.Difficulty, input.Visibility, raw).Scan(&id)
	}
	if e != nil {
		return nil, e
	}
	return r.one(routeProjection+" and t.id=$2", r.user, id)
}
