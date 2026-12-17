-- ETOILE — 0004: permission catalog, role defaults, evaluation criteria, settings, reasons.

insert into permissions (code, label_ar, category) values
  ('seasons.manage','إدارة المواسم','seasons'),
  ('reps.view','عرض المناديب','reps'),
  ('reps.manage','إدارة المناديب','reps'),
  ('schedules.view','عرض المواعيد اليومية','schedules'),
  ('schedules.manage','تعديل المواعيد اليومية','schedules'),
  ('warehouses.manage','إدارة المخازن','warehouses'),
  ('warehouse.view','عرض مركز المخازن','warehouses'),
  ('warehouse.manage','تشغيل المخزن والتحميل','warehouses'),
  ('destinations.manage','إدارة الوجهات','trips'),
  ('trips.view','متابعة الرحلات','trips'),
  ('trips.manage','تعديل الرحلات والمراحل','trips'),
  ('gps.view','مشاهدة الخريطة والمواقع','gps'),
  ('returns.view','عرض المرتجعات','returns'),
  ('returns.manage','اعتماد المرتجعات','returns'),
  ('evaluations.view','عرض التقييمات','evaluations'),
  ('evaluations.manage','إدخال وتعديل التقييمات','evaluations'),
  ('dues.view','عرض المستحقات','dues'),
  ('dues.manage','حساب وتعديل المستحقات','dues'),
  ('alerts.view','عرض التنبيهات','alerts'),
  ('alerts.manage','إدارة قواعد التنبيهات','alerts'),
  ('reports.view','التقارير والتحليلات','reports'),
  ('settings.manage','إعدادات النظام','settings'),
  ('users.view','عرض المستخدمين','users'),
  ('users.manage','إدارة المستخدمين','users'),
  ('permissions.manage','إدارة الصلاحيات','users'),
  ('audit.view','سجل التعديلات','audit'),
  ('ai.use','استخدام المساعد','ai')
on conflict (code) do nothing;

insert into role_permissions (role, permission_code)
select 'season_manager', code from permissions
 where code in ('seasons.manage','reps.view','reps.manage','schedules.view','schedules.manage',
                'warehouses.manage','destinations.manage','trips.view','trips.manage','gps.view',
                'warehouse.view','returns.view','returns.manage','evaluations.view',
                'evaluations.manage','dues.view','dues.manage','alerts.view','alerts.manage',
                'reports.view','audit.view','ai.use')
on conflict do nothing;

insert into role_permissions (role, permission_code)
select 'warehouse_supervisor', code from permissions
 where code in ('warehouse.view','warehouse.manage','trips.view')
on conflict do nothing;

-- evaluation criteria: total 100, per the season sheet
insert into evaluation_criteria (season_id, code, label_ar, max_score, sort_order) values
  (null,'delivery','دقة التسليم',30,1),
  (null,'punctuality','المواعيد',15,2),
  (null,'instructions','التعليمات',15,3),
  (null,'appearance','المظهر',10,4),
  (null,'behavior','السلوك',10,5),
  (null,'returns','المرتجعات',10,6),
  (null,'communication','التواصل',5,7),
  (null,'competitiveness','التنافسي',5,8)
on conflict do nothing;

insert into settings (season_id, key, value) values
  (null,'dues.local_trip','50'::jsonb),
  (null,'dues.travel_trip','75'::jsonb),
  (null,'dues.base_hours','8'::jsonb),
  (null,'dues.overtime_hour','0'::jsonb),
  (null,'gps.min_accuracy_m','150'::jsonb),
  (null,'gps.background_tracking','false'::jsonb),
  (null,'gps.point_interval_seconds','60'::jsonb),
  (null,'ai.enabled','false'::jsonb),
  (null,'ai.mode','"catalog"'::jsonb),
  (null,'sync.retention_days','30'::jsonb),
  (null,'backup.keep_days','7'::jsonb),
  (null,'branding.app_name','"ETOILE SEASON MANAGEMENT"'::jsonb)
on conflict do nothing;

insert into return_reasons (season_id, name) values
  (null,'تالف'),(null,'زيادة كمية'),(null,'طلب العميل ملغي'),(null,'خطأ في التحميل'),(null,'قريب انتهاء الصلاحية')
on conflict do nothing;
