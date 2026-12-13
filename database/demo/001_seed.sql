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

-- Plans from Valhalla / © OpenStreetMap contributors (ODbL), loaded by scripts/demo.py.
CREATE TEMP TABLE demo_routes ON COMMIT DROP AS
SELECT data.*, pg_temp.demo_id('route:' || key) AS id, plan,
       plan->'line' AS line, (plan->>'distance_m')::int AS distance_m
FROM (VALUES
 ('embankment','F1amex','Вдоль Оби на закате','От Михайловской набережной к площади Будагова. Делаем остановку для фото у реки.','Hybrid','easy','public'),
 ('zaeltsovsky','art9440','Заельцовский бор','Круг от улицы Стасова через Сухарную и лесные дорожки. На обратном пути выходим к Гипсовой.','Mountain','medium','public'),
 ('left-bank','shivachan','От Студенческой до Монумента Славы','По проспекту Маркса до площади, затем через Титова к улице Пархоменко.','Hybrid','easy','public'),
 ('botanical','melnikv','Еловый трейл в Академгородке','От Академической к лесным тропам. Возвращаемся по Золотодолинской.','Mountain','medium','public'),
 ('morning','chpsdsh','Утром по Академгородку','По Морскому проспекту в сторону станции Обское Море. Обратно через улицу Учёных.','Hybrid','easy','public'),
 ('training','F1amex','Контрольный круг по центру','Старт и финиш на площади Ленина. Сверяю время у Гагаринской и Берёзовой рощи.','Road','medium','private'),
 ('central','melnikv','С вокзала к Берёзовой роще','Через площадь Ленина и тихие переулки к улице Гоголя. Финиш у метро.','Hybrid','medium','public'),
 ('sea','shivachan','Сеятель — Обское Море','От станции по проспекту Строителей, мимо университета к станции Обское Море и дальше на Золотодолинскую.','Hybrid','medium','public'),
 ('parks','art9440','От Берёзовой рощи к Заельцовскому парку','Пересекаем Красный проспект у Гагаринской, проезжаем по Тимирязева и сворачиваем к бору.','Mountain','medium','public'),
 ('bridges','chpsdsh','Два моста через Обь','Уходим на левый берег через Октябрьский мост. Обратно по Бугринскому с видом на реку.','Road','hard','public'),
 ('academ','melnikv','С Речного в Академгородок','Длинный выезд через Нижнюю Ельцовку и Сеятель. Есть участки вдоль оживлённых дорог.','Road','hard','public'),
 ('center','F1amex','С площади Ленина к Речному','По Красному проспекту к площади Будагова и дальше к Речному вокзалу.','Hybrid','medium','public')
) AS data(key,login,title,description,bike_type,difficulty,visibility)
LEFT JOIN jsonb_each(:'plans'::jsonb) AS tracks(key,plan) USING (key);

INSERT INTO app.routes(id,owner_id,title,description,bike_type,difficulty,visibility,plan)
SELECT id,pg_temp.demo_id(login),title,description,bike_type,difficulty,visibility::app.visibility,plan
FROM demo_routes ON CONFLICT (id) DO UPDATE SET title=excluded.title,description=excluded.description,
 bike_type=excluded.bike_type,difficulty=excluded.difficulty,plan=excluded.plan;

INSERT INTO app.saved_routes(user_id,route_id)
SELECT pg_temp.demo_id('F1amex'),id FROM demo_routes WHERE key IN ('zaeltsovsky','left-bank','morning')
ON CONFLICT DO NOTHING;

-- Stagger each rider's sessions and interpolate timestamps by distance along the path.
WITH ordered AS (
 SELECT *,row_number() OVER (PARTITION BY login ORDER BY key)::int AS slot FROM demo_routes
), recording AS (
 SELECT r.*, n, now() - make_interval(days => n, hours => 3*(slot-1)) AS started_at,
        round(r.distance_m/(3+n/2.0))::int AS duration_s,
        pg_temp.demo_id('ride-client:' || r.key || ':' || n) AS client_id
 FROM ordered r CROSS JOIN generate_series(1,2) AS rides(n)
), tracks AS (
 SELECT recording.*, started_at + make_interval(secs => duration_s) AS ended_at,
        (SELECT jsonb_agg(p || jsonb_build_object('time',started_at + make_interval(secs =>
                   duration_s * fraction), 'segment',0) ORDER BY i)
         FROM (
          SELECT p,i,sum(step) OVER (ORDER BY i)/sum(step) OVER () AS fraction
          FROM (
           SELECT p,i,coalesce(point((p->>'lon')::float * cos(radians((p->>'lat')::float)),(p->>'lat')::float)
                         <-> point((prev->>'lon')::float * cos(radians((p->>'lat')::float)),(prev->>'lat')::float),0) AS step
           FROM (SELECT p,i,lag(p) OVER (ORDER BY i) AS prev
                 FROM jsonb_array_elements(line) WITH ORDINALITY AS points(p,i)) AS segments
          ) AS lengths
         ) AS positions) AS track
 FROM recording
)
INSERT INTO app.rides(id,user_id,client_id,route_id,started_at,ended_at,track,distance_m,duration_s,payload)
SELECT pg_temp.demo_id('ride:' || key || ':' || n),pg_temp.demo_id(login),client_id,id,started_at,ended_at,
       track,distance_m,duration_s,jsonb_build_object('client_id',client_id,'route_id',id,'track',track,
                                                    'started_at',started_at,'ended_at',ended_at)
FROM tracks ON CONFLICT (id) DO UPDATE SET started_at=excluded.started_at, ended_at=excluded.ended_at,
                                           distance_m=excluded.distance_m,duration_s=excluded.duration_s,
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

INSERT INTO app.comments(id,post_id,author_id,text,created_at)
SELECT pg_temp.demo_id('comment:' || key),p.id,pg_temp.demo_id(login),data.text,
       p.created_at + make_interval(mins => minutes)
FROM (VALUES
 ('sunset-1',4,'sunset','art9440','Я за. Встретимся там же у спуска?'),
 ('sunset-2',7,'sunset','F1amex','Да, у лестницы. Добавил встречу в выезды.'),
 ('sunset-3',12,'sunset','shivachan','Я возьму термос. Кто ещё будет чай?'),
 ('sunset-4',15,'sunset','melnikv','Мне налейте! Подъеду со стороны Речного.'),
 ('forest-1',20,'forest','chpsdsh','Сохранил маршрут на воскресенье.')
) AS data(key,minutes,post,login,text)
JOIN app.posts p ON p.id=pg_temp.demo_id('post:' || post)
ON CONFLICT (id) DO UPDATE SET created_at=excluded.created_at;

CREATE TEMP TABLE demo_events ON COMMIT DROP AS
SELECT pg_temp.demo_id('event:' || event.key) AS id,r.owner_id,event.title,event.description,
       (date_trunc('day',now() AT TIME ZONE 'Asia/Novosibirsk') + delta) AT TIME ZONE 'Asia/Novosibirsk' AS starts_at,
       place,r.plan->'line'->0 AS point,r.id AS route_id,conditions,guests
FROM (VALUES
 ('left','left-bank','Знакомство с левым берегом','Едем без спешки до Монумента Славы. На площади Маркса собираем группу после перехода.',interval '1 day 10 hours','Метро Студенческая, проспект Маркса','Любой велосипед. Темп 12–15 км/ч.',ARRAY['art9440','chpsdsh']),
 ('bridges','bridges','Два моста через Обь','Круг через левый берег. После Бугринского моста остановимся на фото.',interval '1 day 15 hours','Речной вокзал, со стороны Обской','Шлем и фонари. Темп 18–22 км/ч.',ARRAY['F1amex','melnikv','shivachan']),
 ('sunset','embankment','Вдоль Оби на закате','Встречаемся у спуска, ждём всех пять минут. У воды остановимся на чай.',interval '2 days 16 hours','Михайловская набережная, южный спуск','Шлем и фонари.',ARRAY['art9440','shivachan','chpsdsh']),
 ('sea','sea','На электричке туда, на велосипеде дальше','Собираемся у станции и едем через университет к Обскому Морю. Финиш на Золотодолинской.',interval '3 days 11 hours','Станция Сеятель','Возьмите замок для остановки у кафе.',ARRAY['melnikv']),
 ('forest','zaeltsovsky','Гравийное утро','Едем в бор, ждём друг друга на развилках.',interval '4 days 9 hours','Улица Стасова, в сторону Холодильной','Покрышки для грунта и вода.',ARRAY['melnikv']),
 ('central','central','Фотопрогулка от вокзала','Ищем старые фасады по пути от вокзала к Берёзовой роще. Будет три остановки.',interval '5 days 12 hours','Вокзал Новосибирск-Главный, ул. Шамшурина','Любой велосипед. Можно с камерой.',ARRAY['shivachan','F1amex']),
 ('trail','botanical','Еловый трейл без гонки','Разбираем повороты в лесу. Сложные участки можно пройти пешком.',interval '6 days 11 hours','Академическая улица, у Золотодолинской','Горный велосипед и шлем.',ARRAY['art9440','chpsdsh']),
 ('parks','parks','Из рощи в бор','От метро через Гагаринскую до Заельцовского парка. Перерыв у Тимирязева.',interval '7 days 10 hours','Метро Берёзовая роща','Темп 15 км/ч. Возьмите термос.',ARRAY['F1amex','shivachan']),
 ('academ','academ','В Академ одним ходом','Держим ровный темп до Сеятеля. На финише решим, кто едет обратно на электричке.',interval '8 days 9 hours','Речной вокзал, со стороны Обской','Опыт езды в городе, запасная камера и вода.',ARRAY['chpsdsh']),
 ('center','center','Короткий выезд после работы','Спускаемся по Красному к Речному. На финише встречаемся у метро.',interval '9 days 18 hours 30 minutes','Площадь Ленина, Вокзальная магистраль','Нужны передний и задний фонари.',ARRAY['shivachan','melnikv']),
 ('coffee','morning','Завтрак в Академгородке','Проедем утренний круг и вместе выберем кофейню.',interval '10 days 9 hours 30 minutes','Академическая улица, у Золотодолинской','Любой велосипед.',ARRAY['art9440','shivachan']),
 ('morning','morning','Кофе после круга','Короткий выезд для знакомства с группой.',interval '-2 days 10 hours','Академическая улица, у Золотодолинской','Любой велосипед.',ARRAY['F1amex'])
) AS event(key,route,title,description,delta,place,conditions,guests)
JOIN app.routes r ON r.id=pg_temp.demo_id('route:' || event.route);

INSERT INTO app.events(id,organizer_id,title,description,starts_at,meeting_place,meeting_point,route_id,conditions)
SELECT id,owner_id,title,description,starts_at,place,point,route_id,conditions FROM demo_events
ON CONFLICT (id) DO UPDATE SET starts_at=excluded.starts_at,title=excluded.title,description=excluded.description,
 meeting_place=excluded.meeting_place,meeting_point=excluded.meeting_point,conditions=excluded.conditions;

INSERT INTO app.event_members(event_id,user_id,joined_at)
SELECT id,owner_id,now()-interval '3 days' FROM demo_events
UNION ALL
SELECT id,pg_temp.demo_id(login),now()-interval '3 days' FROM demo_events CROSS JOIN unnest(guests) AS login
ON CONFLICT DO NOTHING;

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
