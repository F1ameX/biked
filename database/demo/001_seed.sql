BEGIN;
SELECT pg_advisory_xact_lock(52714022);

CREATE OR REPLACE FUNCTION pg_temp.demo_id(key text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$
 SELECT md5('biked-demo-v1:' || key)::uuid
$$;

CREATE TEMP TABLE demo_profiles ON COMMIT DROP AS
SELECT pg_temp.demo_id(login) AS id, login, bio FROM (VALUES
 ('F1amex', 'Собираю компанию на вечерние заезды. Любимый маршрут — вдоль Оби.'),
 ('art9440', 'Гравий, сосновый бор и кофе после финиша.'),
 ('shivachan', 'Катаю в своём темпе и фотографирую по дороге.'),
 ('melnikv', 'Настраиваю велосипед и собираю маршруты без машин.'),
 ('chpsdsh', 'Пробую новые велодорожки Новосибирска и встречаю новичков на выездах.')
) AS data(login,bio);

-- Demo password: Biked-Demo-2026! A login collision with a real account aborts the transaction.
INSERT INTO auth.accounts(id,login,password_hash,moderator)
SELECT id,login,convert_to('$2a$10$xu3D.iqB9tfLJHMvUZwqOu2MsrJ0xhu6RK0R6dYvmYNNjP88EINf2','UTF8'),login='melnikv'
FROM demo_profiles ON CONFLICT (id) DO NOTHING;

INSERT INTO app.profiles(id,display_name,bio)
SELECT id,login,bio FROM demo_profiles ON CONFLICT (id) DO NOTHING;

INSERT INTO app.follows(follower,target)
SELECT pg_temp.demo_id(follower),pg_temp.demo_id(target) FROM (VALUES
 ('F1amex','art9440'), ('F1amex','shivachan'), ('F1amex','chpsdsh'),
 ('art9440','F1amex'), ('shivachan','F1amex'), ('melnikv','F1amex'),
 ('chpsdsh','F1amex'), ('art9440','melnikv')
) AS data(follower,target) ON CONFLICT DO NOTHING;

CREATE TEMP TABLE demo_routes ON COMMIT DROP AS
WITH routes AS (
 SELECT * FROM (VALUES
  ('embankment','F1amex','Вдоль Оби на закате','Вечерний заезд по Михайловской набережной.','hybrid','easy','public',
   ARRAY[55.0078,55.0086,55.0108,55.0128,55.0147,55.0161], ARRAY[82.9305,82.9249,82.9218,82.9183,82.9149,82.9115]),
  ('zaeltsovsky','art9440','Заельцовский бор','Велодорожки и лесные повороты.','gravel','medium','public',
   ARRAY[55.0623,55.0641,55.0651,55.0639,55.0614,55.0598], ARRAY[82.8503,82.8450,82.8377,82.8299,82.8254,82.8195]),
  ('left-bank','shivachan','Левый берег','Короткая прогулка с видом на город.','hybrid','easy','public',
   ARRAY[54.9874,54.9912,54.9955,55.0002,55.0036,55.0060], ARRAY[82.9238,82.9200,82.9184,82.9140,82.9107,82.9072]),
  ('botanical','melnikv','Тропы ботсада','Небольшой круг по тихим тропам.','mountain','medium','public',
   ARRAY[54.8239,54.8258,54.8277,54.8264,54.8244,54.8239], ARRAY[83.1055,83.1092,83.1132,83.1181,83.1128,83.1055]),
  ('morning','chpsdsh','Утром по Академгородку','Асфальт и пологие повороты для спокойного старта.','road','easy','public',
   ARRAY[54.8446,54.8465,54.8500,54.8527,54.8531,54.8521], ARRAY[83.0982,83.0953,83.0934,83.0930,83.0981,83.1035]),
  ('training','F1amex','Контрольный круг','Личный маршрут для тренировок.','road','hard','private',
   ARRAY[55.0323,55.0368,55.0403,55.0384,55.0347,55.0323], ARRAY[82.9100,82.9067,82.9101,82.9179,82.9195,82.9100])
 ) AS data(key,login,title,description,bike_type,difficulty,visibility,latitudes,longitudes)
)
SELECT routes.*, pg_temp.demo_id('route:' || key) AS id, geometry.line, geometry.distance_m
FROM routes CROSS JOIN LATERAL (
 SELECT jsonb_agg(jsonb_build_object('lat',lat,'lon',lon) ORDER BY n) AS line,
        sum(12742000 * asin(sqrt(least(1, sin(radians(lat-prev_lat)/2)^2
          + cos(radians(lat)) * cos(radians(prev_lat)) * sin(radians(lon-prev_lon)/2)^2))))
          FILTER (WHERE prev_lat IS NOT NULL) AS distance_m
 FROM (
  SELECT lat,lon,n,lag(lat) OVER (ORDER BY n) AS prev_lat,lag(lon) OVER (ORDER BY n) AS prev_lon
  FROM unnest(latitudes,longitudes) WITH ORDINALITY AS points(lat,lon,n)
 ) AS segments
) AS geometry;

INSERT INTO app.routes(id,owner_id,title,description,bike_type,difficulty,visibility,plan)
SELECT id,pg_temp.demo_id(login),title,description,bike_type,difficulty,visibility::app.visibility,
       jsonb_build_object('waypoints',jsonb_build_array(line->0,line->-1),'line',line,
                          'distance_m',distance_m,'duration_s',round(distance_m/4)::int,'ascent_m',20)
FROM demo_routes ON CONFLICT (id) DO NOTHING;

INSERT INTO app.saved_routes(user_id,route_id)
SELECT pg_temp.demo_id('F1amex'),id FROM demo_routes WHERE key IN ('zaeltsovsky','left-bank','morning')
ON CONFLICT DO NOTHING;

WITH recording AS (
 SELECT r.*, n, now() - make_interval(days => n) AS started_at,
        round(r.distance_m/(3+n/2.0))::int AS duration_s,
        pg_temp.demo_id('ride-client:' || r.key || ':' || n) AS client_id
 FROM demo_routes r CROSS JOIN generate_series(1,2) AS rides(n)
), tracks AS (
 SELECT recording.*, started_at + make_interval(secs => duration_s) AS ended_at,
        (SELECT jsonb_agg(p || jsonb_build_object('time',started_at + make_interval(secs =>
                   duration_s * (i-1)::double precision / (jsonb_array_length(line)-1)), 'segment',0) ORDER BY i)
         FROM jsonb_array_elements(line) WITH ORDINALITY AS points(p,i)) AS track
 FROM recording
)
INSERT INTO app.rides(id,user_id,client_id,route_id,started_at,ended_at,track,distance_m,duration_s,payload)
SELECT pg_temp.demo_id('ride:' || key || ':' || n),pg_temp.demo_id(login),client_id,id,started_at,ended_at,
       track,distance_m,duration_s,jsonb_build_object('client_id',client_id,'route_id',id,'track',track,
                                                    'started_at',started_at,'ended_at',ended_at)
FROM tracks ON CONFLICT (id) DO UPDATE SET started_at=excluded.started_at, ended_at=excluded.ended_at,
                                           track=excluded.track, payload=excluded.payload;

INSERT INTO app.posts(id,author_id,created_at,text,visibility,route_id,ride_id,mentions)
SELECT pg_temp.demo_id('post:' || key),pg_temp.demo_id(login),now() - age,text,visibility::app.visibility,
       pg_temp.demo_id('route:' || route),pg_temp.demo_id('ride:' || ride),mention_ids
FROM (VALUES
 ('sunset','F1amex',interval '3 hours','Поймали закат на набережной. В следующий раз задержимся у воды подольше.','public','embankment','embankment:1',ARRAY[pg_temp.demo_id('art9440')]),
 ('forest','art9440',interval '1 day','В бору сухо. У дальней развилки есть короткий подъём, дальше ровно.','public','zaeltsovsky',NULL,'{}'::uuid[]),
 ('bridge','shivachan',interval '2 days','Наконец проехала левый берег без спешки. Отметила маршрут на карте.','public','left-bank',NULL,'{}'::uuid[]),
 ('workshop','melnikv',interval '3 days','После регулировки переключатель больше не шумит. Завтра проверю на подъёме.','followers',NULL,NULL,'{}'::uuid[]),
 ('first','chpsdsh',interval '4 days','Первый выезд по Академгородку этой недели. Кто со мной в следующий раз?','public','morning',NULL,'{}'::uuid[])
) AS data(key,login,age,text,visibility,route,ride,mention_ids) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.likes(post_id,user_id)
SELECT pg_temp.demo_id('post:' || post),pg_temp.demo_id(login) FROM (VALUES
 ('sunset','art9440'),('sunset','shivachan'),('sunset','chpsdsh'),('forest','F1amex'),('bridge','F1amex'),('first','melnikv')
) AS data(post,login) ON CONFLICT DO NOTHING;

INSERT INTO app.comments(id,post_id,author_id,text)
SELECT pg_temp.demo_id('comment:' || key),pg_temp.demo_id('post:' || post),pg_temp.demo_id(login),text FROM (VALUES
 ('sunset-1','sunset','art9440','Я за. Встретимся там же у спуска?'),
 ('sunset-2','sunset','F1amex','Да, у лестницы. Добавил встречу в выезды.'),
 ('forest-1','forest','chpsdsh','Сохранил маршрут на воскресенье.')
) AS data(key,post,login,text) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.events(id,organizer_id,title,description,starts_at,meeting_place,meeting_point,route_id,conditions)
SELECT pg_temp.demo_id('event:' || key),r.owner_id,event.title,event.description,now()+delta,
       place,r.plan->'line'->0,r.id,conditions
FROM (VALUES
 ('sunset','embankment','Вдоль Оби на закате','Неспешный заезд, после финиша остановимся у воды.',interval '1 day','Спуск к набережной','Шлем и передний фонарь.'),
 ('forest','zaeltsovsky','Гравийное утро','Едем по лесу, ждём друг друга на развилках.',interval '4 days','Вход в Заельцовский парк','Покрышки для грунта и вода.'),
 ('morning','morning','Кофе после круга','Короткий выезд для знакомства с группой.',interval '-2 days','У Дома учёных','Любой велосипед.')
) AS event(key,route,title,description,delta,place,conditions)
JOIN app.routes r ON r.id=pg_temp.demo_id('route:' || event.route)
ON CONFLICT (id) DO UPDATE SET starts_at=excluded.starts_at;

INSERT INTO app.event_members(event_id,user_id,joined_at)
SELECT pg_temp.demo_id('event:' || event),pg_temp.demo_id(login),now() - interval '3 days' FROM (VALUES
 ('sunset','F1amex'),('sunset','art9440'),('sunset','shivachan'),('sunset','chpsdsh'),
 ('forest','art9440'),('forest','melnikv'),('morning','chpsdsh'),('morning','F1amex')
) AS data(event,login) ON CONFLICT DO NOTHING;

INSERT INTO app.challenges(id,owner_id,title,metric,target,starts_at,ends_at)
SELECT pg_temp.demo_id('challenge:' || key),pg_temp.demo_id(owner),title,metric,target,
       now() - interval '7 days',now() + interval '14 days'
FROM (VALUES
 ('ten-km',NULL,'10 километров за неделю','distance_m',10000),
 ('ride-together',NULL,'Три выезда в седле','ride_count',3),
 ('personal','F1amex','Мои первые две поездки','ride_count',2)
) AS data(key,owner,title,metric,target)
ON CONFLICT (id) DO UPDATE SET starts_at=excluded.starts_at,ends_at=excluded.ends_at;

INSERT INTO app.challenge_members(challenge_id,user_id)
SELECT pg_temp.demo_id('challenge:' || challenge),pg_temp.demo_id(login) FROM (VALUES
 ('ten-km','F1amex'),('ten-km','art9440'),('ten-km','shivachan'),('ten-km','melnikv'),('ten-km','chpsdsh'),
 ('ride-together','F1amex'),('ride-together','art9440'),('ride-together','chpsdsh'),('personal','F1amex')
) AS data(challenge,login) ON CONFLICT DO NOTHING;

INSERT INTO app.listings(id,seller_id,title,category,description,condition,price_minor,currency,location,photos)
SELECT pg_temp.demo_id('listing:' || key),pg_temp.demo_id(login),title,category,description,condition,price,'RUB','Новосибирск','{}'
FROM (VALUES
 ('helmet','melnikv','Велошлем, размер M','gear','Синий городской шлем. Примерка на площади Маркса.','used',320000),
 ('bag','shivachan','Подседельная сумка 1 л','gear','Помещаются запасная камера и мультитул.','used',140000),
 ('pedals','chpsdsh','Педали для города','parts','Пара платформенных педалей, резьба 9/16″.','new',180000)
) AS data(key,login,title,category,description,condition,price) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.chats(id,a,b,updated_at)
SELECT pg_temp.demo_id('chat:' || key),least(pg_temp.demo_id('F1amex'),pg_temp.demo_id(peer)),
       greatest(pg_temp.demo_id('F1amex'),pg_temp.demo_id(peer)),now()-age
FROM (VALUES ('riding','art9440',interval '1 hour'),('market','melnikv',interval '1 day'),
             ('archived','chpsdsh',interval '3 days')) AS data(key,peer,age) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.hidden_chats(chat_id,user_id)
VALUES (pg_temp.demo_id('chat:archived'),pg_temp.demo_id('F1amex')) ON CONFLICT DO NOTHING;

WITH messages AS (
 SELECT key,chat,login,text,age,pg_temp.demo_id('message-client:' || key) AS client_id,
        pg_temp.demo_id('route:' || route) AS route_id,pg_temp.demo_id('listing:' || listing) AS listing_id
 FROM (VALUES
  ('plan','riding','art9440','Привет! Поедем на набережную в этот раз?',interval '2 hours','embankment',NULL),
  ('photo','riding','F1amex','Да! Вот какой был закат вчера.',interval '1 hour',NULL,NULL),
  ('helmet','market','F1amex','Привет, шлем ещё в продаже?',interval '2 days',NULL,'helmet'),
  ('reply','market','melnikv','Да, могу привезти на следующий выезд.',interval '1 day',NULL,NULL),
  ('archive','archived','chpsdsh','Спасибо за вчерашнюю поездку!',interval '3 days',NULL,NULL)
 ) AS data(key,chat,login,text,age,route,listing)
)
INSERT INTO app.messages(id,chat_id,sender_id,client_id,sent_at,text,route_id,listing_id,payload)
SELECT pg_temp.demo_id('message:' || key),pg_temp.demo_id('chat:' || chat),pg_temp.demo_id(login),client_id,
       now()-age,text,route_id,listing_id,
       jsonb_strip_nulls(jsonb_build_object('client_id',client_id,'text',text,'route_id',route_id,'listing_id',listing_id))
FROM messages ON CONFLICT (id) DO NOTHING;

INSERT INTO app.fit_sessions(id,user_id,client_id,created_at,status,payload,result,failure)
SELECT pg_temp.demo_id('fit:' || key),pg_temp.demo_id('F1amex'),pg_temp.demo_id('fit-client:' || key),
       now()-age,status,jsonb_build_object('client_id',pg_temp.demo_id('fit-client:' || key),
                                          'bike_model','Гравийный велосипед','height_cm',178,'second_view','rear'),
       result::jsonb,failure::jsonb
FROM (VALUES
 ('success',interval '2 days','completed','{"summary":"Демо-замер. Сгибание колена в нижней точке — 39°.","recommendations":["Сохраните высоту седла и повторите замер после нескольких поездок."]}',NULL),
 ('retry',interval '5 days','failed',NULL,'{"field":"video","reason":"Демо: колено было закрыто в большей части кадров."}')
) AS data(key,age,status,result,failure) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.notices(id,user_id,category,object_id,object_type,read)
SELECT pg_temp.demo_id('notice:' || key),pg_temp.demo_id(login),category,pg_temp.demo_id(object_key),kind,read
FROM (VALUES
 ('reaction','F1amex','reaction','post:sunset','post',false),
 ('comment','F1amex','comment','post:sunset','post',false),
 ('message','F1amex','message','chat:market','chat',true),
 ('event','art9440','event','event:sunset','event',false)
) AS data(key,login,category,object_key,kind,read) ON CONFLICT (id) DO NOTHING;

INSERT INTO app.preferences(user_id,settings)
SELECT id,jsonb_build_object('message',true,'reaction',login<>'melnikv','comment',true,'achievement',true,'event',true)
FROM demo_profiles ON CONFLICT (user_id) DO NOTHING;

INSERT INTO app.devices(id,user_id,token,platform)
VALUES (pg_temp.demo_id('device:iphone'),pg_temp.demo_id('F1amex'),'biked-demo-only','ios') ON CONFLICT (id) DO NOTHING;

INSERT INTO app.reports(id,author_id,target_type,target_id,reason)
VALUES (pg_temp.demo_id('report:bag'),pg_temp.demo_id('art9440'),'listing',pg_temp.demo_id('listing:bag'),
        'Демо-жалоба: нужно уточнить состояние товара в описании.') ON CONFLICT (id) DO NOTHING;

COMMIT;
