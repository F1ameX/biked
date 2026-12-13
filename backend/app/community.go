package main

import (
	"encoding/json"
	"github.com/jackc/pgx/v5"
	"strconv"
)

const profileView = `select jsonb_strip_nulls(to_jsonb(p)||jsonb_build_object('followed',exists(select from app.follows where follower=$1 and target=p.id),'moderator',case when p.id=$1 then (select moderator from auth.accounts where id=$1) else false end,'followers',(select count(*) from app.follows where target=p.id),'following',(select count(*) from app.follows where follower=p.id))) from app.profiles p where id=$2 and app.can_view($1,id,visibility)`
const postView = `select jsonb_strip_nulls(to_jsonb(p)-array['route_id','ride_id'] || jsonb_build_object(
 'route_id',(select id from app.routes where id=p.route_id and app.can_view($1,owner_id,visibility)),
 'ride_id',(select id from app.rides where id=p.ride_id and user_id=$1),
 'likes',(select count(*) from app.likes where post_id=p.id),'liked',exists(select from app.likes where post_id=p.id and user_id=$1),
 'comments',(select count(*) from app.comments where post_id=p.id))) from app.posts p where app.can_view($1,author_id,visibility)`

func (r request) notice(user, category, kind, id string) error {
	if user == r.user {
		return nil
	}
	return r.exec(`insert into app.notices(user_id,category,object_type,object_id)
 select $1,$2,$3,$4 where coalesce((select (settings->>$2)::boolean from app.preferences where user_id=$1),true)`, user, category, kind, id)
}
func (r request) profile() (any, error) {
	switch r.op {
	case "patchMe":
		var in struct {
			Avatar string `json:"avatar_id"`
		}
		_ = json.Unmarshal(r.body, &in)
		if in.Avatar != "" {
			if e := r.mediaOwned([]string{in.Avatar}, "avatar"); e != nil {
				return nil, e
			}
		}
		if e := r.exec(`update app.profiles set display_name=coalesce($2::jsonb->>'display_name',display_name),bio=coalesce($2->>'bio',bio),avatar_id=coalesce(($2->>'avatar_id')::uuid,avatar_id),visibility=coalesce(($2->>'visibility')::app.visibility,visibility) where id=$1`, r.user, r.body); e != nil {
			return nil, e
		}
		fallthrough
	case "getMe":
		return r.one(profileView, r.user, r.user)
	case "getUsersById":
		return r.one(profileView, r.user, r.id)
	case "putUsersByIdFollow":
		return nil, r.exec("insert into app.follows values($1,$2) on conflict do nothing", r.user, r.id)
	case "deleteUsersByIdFollow":
		return nil, r.exec("delete from app.follows where follower=$1 and target=$2", r.user, r.id)
	case "getMeStats":
		return r.one("select jsonb_build_object('ride_count',count(*),'distance_m',coalesce(sum(distance_m),0),'duration_s',coalesce(sum(duration_s),0)) from app.rides where user_id=$1", r.user)
	case "getMeHistory":
		return r.page(`select to_jsonb(t) from (select 'ride' as kind,id as object_id,'Велотренировка' as title,started_at as at from app.rides where user_id=$1
 union all select 'event_created',id,title,created_at from app.events where organizer_id=$1
 union all select 'event_joined',e.id,e.title,m.joined_at from app.events e join app.event_members m on m.event_id=e.id where m.user_id=$1 and e.organizer_id<>$1) t
 where $2='' or kind=$2 order by at desc,object_id`, r.user, r.query.Get("kind"))
	}
	return nil, invalid()
}
func (r request) posts() (any, error) {
	switch r.op {
	case "getPosts":
		return r.page(postView+" order by p.created_at desc,p.id", r.user)
	case "getPostsById":
		return r.one(postView+" and p.id=$2", r.user, r.id)
	case "postPosts":
		var in struct {
			Text, Visibility string
			Photos, Mentions []string
			Route            string `json:"route_id"`
			Ride             string `json:"ride_id"`
		}
		if json.Unmarshal(r.body, &in) != nil {
			return nil, invalid()
		}
		if e := r.mediaOwned(in.Photos, "post"); e != nil {
			return nil, e
		}
		if in.Route != "" {
			if e := r.routeAccess(in.Route); e != nil {
				return nil, e
			}
		}
		if in.Ride != "" {
			if _, e := r.one(rideView, r.user, in.Ride); e != nil {
				return nil, e
			}
		}
		var id string
		e := r.tx.QueryRow(r.Context, `insert into app.posts(author_id,text,visibility,photos,mentions,route_id,ride_id) values($1,$2,$3,coalesce($4,'{}'::uuid[]),coalesce($5,'{}'::uuid[]),nullif($6,'')::uuid,nullif($7,'')::uuid) returning id`, r.user, in.Text, in.Visibility, in.Photos, in.Mentions, in.Route, in.Ride).Scan(&id)
		if e != nil {
			return nil, e
		}
		return r.one(postView+" and p.id=$2", r.user, id)
	}
	var author string
	e := r.tx.QueryRow(r.Context, "select author_id from app.posts where id=$2 and app.can_view($1,author_id,visibility) for share", r.user, r.id).Scan(&author)
	if e != nil {
		return nil, e
	}
	switch r.op {
	case "getPostsByIdComments":
		return r.page("select to_jsonb(c)-'post_id' from app.comments c where post_id=$1 order by created_at,id", r.id)
	case "postPostsByIdComments":
		v, e := r.one("insert into app.comments(post_id,author_id,text) values($1,$2,$3::jsonb->>'text') returning to_jsonb(comments)-'post_id'", r.id, r.user, r.body)
		if e == nil {
			e = r.notice(author, "comment", "post", r.id)
		}
		return v, e
	case "putPostsByIdLike":
		t, e := r.tx.Exec(r.Context, "insert into app.likes values($1,$2) on conflict do nothing", r.id, r.user)
		if e == nil && t.RowsAffected() > 0 {
			e = r.notice(author, "reaction", "post", r.id)
		}
		return nil, e
	case "deletePostsByIdLike":
		return nil, r.exec("delete from app.likes where post_id=$1 and user_id=$2", r.id, r.user)
	}
	return nil, invalid()
}

const eventView = `select jsonb_strip_nulls(to_jsonb(e)-array['created_at','route_id'] || jsonb_build_object('route_id',(select id from app.routes where id=e.route_id and app.can_view($1,owner_id,visibility)),'registration',case when starts_at<=now() then 'ended' else 'open' end,
 'participants',(select count(*) from app.event_members where event_id=e.id),'joined',exists(select from app.event_members where event_id=e.id and user_id=$1))) from app.events e`

func (r request) events() (any, error) {
	switch r.op {
	case "getEvents":
		return r.page(eventView+" where title ilike '%'||$2||'%' order by starts_at,id", r.user, r.query.Get("q"))
	case "getEventsById":
		return r.one(eventView+" where id=$2", r.user, r.id)
	case "postEvents":
		var in struct {
			Route    string `json:"route_id"`
			Invitees []string
		}
		_ = json.Unmarshal(r.body, &in)
		if in.Route != "" {
			if e := r.routeAccess(in.Route); e != nil {
				return nil, e
			}
		}
		var id string
		e := r.tx.QueryRow(r.Context, `insert into app.events(organizer_id,title,description,starts_at,meeting_place,meeting_point,route_id,conditions)
 select $1,b->>'title',b->>'description',(b->>'starts_at')::timestamptz,b->>'meeting_place',b->'meeting_point',(b->>'route_id')::uuid,b->>'conditions' from (select $2::jsonb b) t where (b->>'starts_at')::timestamptz>now() returning id`, r.user, r.body).Scan(&id)
		if e == pgx.ErrNoRows {
			return nil, invalid()
		}
		if e != nil {
			return nil, e
		}
		if e = r.exec("insert into app.event_members(event_id,user_id) values($1,$2)", id, r.user); e != nil {
			return nil, e
		}
		for _, u := range in.Invitees {
			if e = r.notice(u, "event", "event", id); e != nil {
				return nil, e
			}
		}
		return r.one(eventView+" where id=$2", r.user, id)
	case "getEventsByIdParticipants":
		var allowed bool
		e := r.tx.QueryRow(r.Context, "select exists(select from app.event_members where event_id=$1 and user_id=$2)", r.id, r.user).Scan(&allowed)
		if e != nil {
			return nil, e
		}
		if !allowed {
			return nil, problem{403, "MEMBERS_ONLY"}
		}
		return r.page("select jsonb_strip_nulls(jsonb_build_object('user_id',p.id,'display_name',display_name,'avatar_id',avatar_id)) from app.event_members m join app.profiles p on p.id=m.user_id where event_id=$1 order by p.id", r.id)
	case "putEventsByIdMembership", "deleteEventsByIdMembership":
		var open, joined bool
		e := r.tx.QueryRow(r.Context, `select starts_at>now(),
 exists(select from app.event_members where event_id=e.id and user_id=$2)
 from app.events e where id=$1 for share`, r.id, r.user).Scan(&open, &joined)
		if e != nil {
			return nil, e
		}
		if !open {
			if r.op == "putEventsByIdMembership" && joined {
				return nil, nil
			}
			return nil, problem{409, "REGISTRATION_CLOSED"}
		}
		if r.op == "deleteEventsByIdMembership" {
			return nil, r.exec("delete from app.event_members where event_id=$1 and user_id=$2", r.id, r.user)
		}
		return nil, r.exec("insert into app.event_members(event_id,user_id) values($1,$2) on conflict do nothing", r.id, r.user)
	}
	return nil, invalid()
}

const challengeView = `select (to_jsonb(c)-'owner_id') || jsonb_build_object('joined',m.user_id is not null,'participants',(select count(*) from app.challenge_members where challenge_id=c.id),
 'progress',case when m.user_id is null then 0 else (select case c.metric when 'ride_count' then count(*) when 'distance_m' then coalesce(sum(distance_m),0) else coalesce(sum(duration_s),0) end from app.rides where user_id=$1 and ended_at between c.starts_at and c.ends_at) end)
 from app.challenges c left join app.challenge_members m on m.challenge_id=c.id and m.user_id=$1 where (c.owner_id is null or c.owner_id=$1)`

func (r request) challenges() (any, error) {
	switch r.op {
	case "getChallenges":
		return r.page(challengeView+" order by c.ends_at desc,c.id", r.user)
	case "getMeGoals":
		return r.page(challengeView+" and c.owner_id=$1 order by c.ends_at desc,c.id", r.user)
	case "postMeGoals":
		var id string
		e := r.tx.QueryRow(r.Context, `insert into app.challenges(owner_id,title,metric,target,starts_at,ends_at) select $1,b->>'title',b->>'metric',(b->>'target')::float8,(b->>'starts_at')::timestamptz,(b->>'ends_at')::timestamptz from (select $2::jsonb b)t returning id`, r.user, r.body).Scan(&id)
		if e != nil {
			return nil, e
		}
		if e = r.exec("insert into app.challenge_members values($1,$2)", id, r.user); e != nil {
			return nil, e
		}
		return r.one(challengeView+" and c.id=$2", r.user, id)
	case "putChallengesByIdMembership":
		var id string
		e := r.tx.QueryRow(r.Context, "select id from app.challenges where id=$2 and (owner_id is null or owner_id=$1) and ends_at>now()", r.user, r.id).Scan(&id)
		if e != nil {
			return nil, e
		}
		return nil, r.exec("insert into app.challenge_members values($1,$2) on conflict do nothing", id, r.user)
	case "getMeAchievements":
		return r.page(`select jsonb_build_object('id',c.id,'title',c.title,'description','Цель достигнута','earned_at',min(t.ended_at)) from app.challenges c join app.challenge_members m on m.challenge_id=c.id and m.user_id=$1
 cross join lateral (select ended_at,sum(case c.metric when 'ride_count' then 1 when 'distance_m' then distance_m else duration_s end) over(order by ended_at,id) as achieved from app.rides where user_id=$1 and ended_at between c.starts_at and c.ends_at)t where achieved>=c.target group by c.id order by min(t.ended_at) desc,c.id`, r.user)
	case "getRankings":
		metric := r.query.Get("metric")
		if metric == "" {
			metric = "distance_m"
		}
		return r.page(`with scores as (select p.id,p.display_name,p.avatar_id,case $2 when 'ride_count' then count(*) when 'duration_s' then sum(duration_s) else sum(distance_m) end as value from app.rides r join app.profiles p on p.id=r.user_id where app.can_view($1,p.id,p.visibility) and ended_at between coalesce(nullif($3,'')::timestamptz,date_trunc('month',now())) and coalesce(nullif($4,'')::timestamptz,now()) group by p.id) select jsonb_build_object('user',jsonb_strip_nulls(jsonb_build_object('user_id',id,'display_name',display_name,'avatar_id',avatar_id)),'rank',rank() over(order by value desc),'value',value,'metric',$2::text,'starts_at',coalesce(nullif($3,'')::timestamptz,date_trunc('month',now())),'ends_at',coalesce(nullif($4,'')::timestamptz,now())) from scores order by value desc,id`, r.user, metric, r.query.Get("starts_at"), r.query.Get("ends_at"))
	}
	return nil, invalid()
}
func (r request) listings() (any, error) {
	switch r.op {
	case "getListingsById":
		return r.one("select to_jsonb(l) from app.listings l where id=$1", r.id)
	case "getListings":
		lo, hi := r.query.Get("min_price_minor"), r.query.Get("max_price_minor")
		a, _ := strconv.ParseInt(lo, 10, 64)
		b, _ := strconv.ParseInt(hi, 10, 64)
		if lo != "" && hi != "" && a > b {
			return nil, invalid()
		}
		return r.page(`select to_jsonb(l) from app.listings l where title ilike '%'||$1||'%' and ($2='' or category=$2) and ($3='' or currency=$3) and price_minor>=coalesce(nullif($4,'')::bigint,0) and price_minor<=coalesce(nullif($5,'')::bigint,9223372036854775807) order by id`, r.query.Get("q"), r.query.Get("category"), r.query.Get("currency"), lo, hi)
	}
	var in struct{ Photos []string }
	_ = json.Unmarshal(r.body, &in)
	if e := r.mediaOwned(in.Photos, "listing"); e != nil {
		return nil, e
	}
	const fields = `b.title,b.category,b.description,b.condition,b.price_minor,b.currency,b.location,b.photos,coalesce(b.attributes,'[]'::jsonb)`
	const data = `jsonb_populate_record(null::app.listings,$2::jsonb) b`
	if r.op == "putListingsById" {
		return r.one("update app.listings l set (title,category,description,condition,price_minor,currency,location,photos,attributes)=("+fields+") from "+data+" where l.id=$3 and l.seller_id=$1 returning to_jsonb(l)", r.user, r.body, r.id)
	}
	return r.one("insert into app.listings(seller_id,title,category,description,condition,price_minor,currency,location,photos,attributes) select $1,"+fields+" from "+data+" returning to_jsonb(listings)", r.user, r.body)
}

func (r request) profileCollections() (any, error) {
	const members = "select jsonb_strip_nulls(jsonb_build_object('user_id',p.id,'display_name',display_name,'avatar_id',case when app.can_view($1,p.id,p.visibility) then avatar_id end)) from app.profiles p "
	switch r.op {
	case "findUsers":
		return r.page(members+"where app.can_view($1,p.id,p.visibility) and p.id<>$1 and p.display_name ilike '%'||$2||'%' order by display_name,p.id", r.user, r.query.Get("q"))
	case "myFollowers":
		return r.page(members+"join app.follows f on f.follower=p.id where target=$1 order by p.id", r.user)
	case "myFollowing":
		return r.page(members+"join app.follows f on f.target=p.id where follower=$1 order by p.id", r.user)
	case "myPosts":
		return r.page(postView+" and p.author_id=$1 order by p.created_at desc,p.id", r.user)
	case "myChallenges":
		return r.page(challengeView+" and m.user_id=$1 order by ends_at desc,c.id", r.user)
	case "myEvents":
		return r.page(eventView+" where organizer_id=$1 or exists(select from app.event_members where event_id=e.id and user_id=$1) order by starts_at desc,e.id", r.user)
	}
	return nil, invalid()
}
