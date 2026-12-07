package main

import (
	"encoding/json"
)

const chatView = `select jsonb_strip_nulls(jsonb_build_object('id',c.id,'updated_at',c.updated_at,'peer',jsonb_build_object('user_id',p.id,'display_name',p.display_name,'avatar_id',p.avatar_id),
 'last_text',(select text from app.messages where chat_id=c.id order by sent_at desc,id desc limit 1))) from app.chats c join app.profiles p on p.id=case when c.a=$1 then c.b else c.a end where $1 in(c.a,c.b)`
const messageView = `select jsonb_strip_nulls(to_jsonb(m)-array['chat_id','payload','route_id'] || jsonb_build_object('route_id',(select id from app.routes where id=m.route_id and app.can_view($1,owner_id,visibility)))) from app.messages m where chat_id=$2`

func (r request) chats() (any, error) {
	switch r.op {
	case "getChats":
		return r.page(chatView+" and not exists(select from app.hidden_chats where chat_id=c.id and user_id=$1) and p.display_name ilike '%'||$2||'%' order by c.updated_at desc,c.id", r.user, r.query.Get("q"))
	case "postChats", "putListingsByIdDialog":
		var peer string
		if r.op == "postChats" {
			var in struct {
				Peer string `json:"peer_id"`
			}
			if json.Unmarshal(r.body, &in) != nil {
				return nil, invalid()
			}
			peer = in.Peer
		} else {
			if e := r.tx.QueryRow(r.Context, "select seller_id from app.listings where id=$1", r.id).Scan(&peer); e != nil {
				return nil, e
			}
		}
		if peer == r.user {
			return nil, invalid()
		}
		var id string
		e := r.tx.QueryRow(r.Context, "insert into app.chats(a,b) values(least($1::uuid,$2::uuid),greatest($1::uuid,$2::uuid)) on conflict(a,b) do update set a=excluded.a returning id", r.user, peer).Scan(&id)
		if e != nil {
			return nil, e
		}
		if e = r.exec("delete from app.hidden_chats where chat_id=$1 and user_id=$2", id, r.user); e != nil {
			return nil, e
		}
		return r.one(chatView+" and c.id=$2", r.user, id)
	}
	var peer string
	e := r.tx.QueryRow(r.Context, "select case when a=$1 then b else a end from app.chats where id=$2 and $1 in(a,b) for update", r.user, r.id).Scan(&peer)
	if e != nil {
		return nil, e
	}
	switch r.op {
	case "deleteMeChatsById":
		return nil, r.exec("insert into app.hidden_chats values($1,$2) on conflict do nothing", r.id, r.user)
	case "getChatsByIdMessages":
		return r.page(messageView+" order by sent_at desc,m.id desc", r.user, r.id)
	case "postChatsByIdMessages":
		var in struct {
			Client string `json:"client_id"`
			Photo  string `json:"photo_id"`
			Route  string `json:"route_id"`
		}
		_ = json.Unmarshal(r.body, &in)
		if in.Photo != "" {
			if e = r.mediaOwned([]string{in.Photo}, "chat"); e != nil {
				return nil, e
			}
		}
		if in.Route != "" {
			if e = r.routeAccess(in.Route); e != nil {
				return nil, e
			}
		}
		var id string
		var fresh bool
		e = r.tx.QueryRow(r.Context, `insert into app.messages(chat_id,sender_id,client_id,text,photo_id,route_id,listing_id,payload)
 select $1,$2,(b->>'client_id')::uuid,b->>'text',(b->>'photo_id')::uuid,(b->>'route_id')::uuid,(b->>'listing_id')::uuid,b from (select $3::jsonb b)t
 on conflict(sender_id,client_id) do update set client_id=excluded.client_id where app.messages.chat_id=excluded.chat_id and app.messages.payload=excluded.payload returning id,(xmax=0)`, r.id, r.user, r.body).Scan(&id, &fresh)
		if e != nil {
			return nil, replayError(e)
		}
		if fresh {
			if e = r.exec("update app.chats set updated_at=now() where id=$1", r.id); e != nil {
				return nil, e
			}
			if e = r.exec("delete from app.hidden_chats where chat_id=$1", r.id); e != nil {
				return nil, e
			}
			if e = r.notice(peer, "message", "chat", r.id); e != nil {
				return nil, e
			}
		}
		return r.one(messageView+" and m.id=$3", r.user, r.id, id)
	}
	return nil, invalid()
}

const prefs = `'{"message":true,"reaction":true,"comment":true,"achievement":true,"event":true}'::jsonb`

func (r request) settings() (any, error) {
	switch r.op {
	case "getMeNotifications":
		return r.page("select to_jsonb(n)-'user_id' from app.notices n where user_id=$1 order by created_at desc,id", r.user)
	case "getMeNotificationPreferences":
		return r.one("select coalesce((select settings from app.preferences where user_id=$1),"+prefs+")", r.user)
	case "putMeNotificationPreferences":
		return r.one("insert into app.preferences values($1,$2) on conflict(user_id) do update set settings=excluded.settings returning settings", r.user, r.body)
	case "putMePushDevicesById":
		return nil, r.exec("insert into app.devices select $1,$2,$3::jsonb->>'token',$3->>'platform' on conflict(id) do update set user_id=excluded.user_id,token=excluded.token,platform=excluded.platform where app.devices.user_id=excluded.user_id", r.id, r.user, r.body)
	}
	return nil, invalid()
}

const reportProjection = "to_jsonb(reports)-array['author_id','decided_at','decided_by']"

func (r request) moderation() (any, error) {
	tables := map[string]string{"user": "app.profiles", "post": "app.posts", "comment": "app.comments", "listing": "app.listings", "event": "app.events"}
	if r.op == "postReports" {
		var in struct {
			Type   string `json:"target_type"`
			Target string `json:"target_id"`
			Reason string
		}
		_ = json.Unmarshal(r.body, &in)
		table, ok := tables[in.Type]
		if !ok {
			return nil, invalid()
		}
		return r.one("insert into app.reports(author_id,target_type,target_id,reason) select $1,$2,$3,$4 where exists(select from "+table+" where id=$3) returning "+reportProjection, r.user, in.Type, in.Target, in.Reason)
	}
	var mod bool
	if e := r.tx.QueryRow(r.Context, "select moderator from auth.accounts where id=$1", r.user).Scan(&mod); e != nil {
		return nil, e
	}
	if !mod {
		return nil, problem{403, "MODERATOR_REQUIRED"}
	}
	if r.op == "getModerationReports" {
		return r.page("select " + reportProjection + " from app.reports where status='open' order by id")
	}
	var kind, id, state string
	e := r.tx.QueryRow(r.Context, "select target_type,target_id,status from app.reports where id=$1 for update", r.id).Scan(&kind, &id, &state)
	if e != nil {
		return nil, e
	}
	if state != "open" {
		return nil, problem{409, "REPORT_RESOLVED"}
	}
	var in struct{ Action string }
	_ = json.Unmarshal(r.body, &in)
	switch in.Action {
	case "block_account":
		if kind != "user" {
			return nil, invalid()
		}
		if e = r.changed("update auth.accounts set blocked=true where id=$1", id); e != nil {
			return nil, e
		}
		if e = r.exec("delete from auth.sessions where user_id=$1", id); e != nil {
			return nil, e
		}
	case "remove_content":
		table, ok := tables[kind]
		if !ok || kind == "user" {
			return nil, invalid()
		}
		if e = r.changed("delete from "+table+" where id=$1", id); e != nil {
			return nil, e
		}
	case "dismiss":
	default:
		return nil, invalid()
	}
	return r.one("update app.reports set status='resolved',decision=$3,decided_by=$2,decided_at=now() where id=$1 returning "+reportProjection, r.id, r.user, r.body)
}
