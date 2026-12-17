export type Role = 'super_admin' | 'season_manager' | 'warehouse_supervisor' | 'rep';

export type Profile = {
  id: string;
  display_name: string;
  role: Role;
  warehouse_id: string | null;
};

export type Season = {
  id: string; name: string; type: string; starts_on: string; ends_on: string; status: string;
};

export type Rep = {
  id: string; season_id: string; code: string | null; full_name: string; phone: string | null;
  warehouse_id: string | null; status: 'active' | 'suspended' | 'archived'; max_destinations: number;
};

export type Schedule = {
  id: string; rep_id: string; work_date: string; required_arrival_at: string;
  required_departure_at: string | null; grace_minutes: number; note: string | null;
};

export type Warehouse = {
  id: string; name: string; code: string | null;
};
