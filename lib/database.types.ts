export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  graphql_public: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      graphql: {
        Args: {
          extensions?: Json
          operationName?: string
          query?: string
          variables?: Json
        }
        Returns: Json
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      achievement_definitions: {
        Row: {
          audience: Database["public"]["Enums"]["challenge_audience"]
          code: string
          created_at: string
          description: string | null
          icon: string | null
          id: string
          name: string
          status: string
          studio_id: string | null
          threshold: number | null
          trigger_type: string
        }
        Insert: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          code: string
          created_at?: string
          description?: string | null
          icon?: string | null
          id?: string
          name: string
          status?: string
          studio_id?: string | null
          threshold?: number | null
          trigger_type: string
        }
        Update: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          code?: string
          created_at?: string
          description?: string | null
          icon?: string | null
          id?: string
          name?: string
          status?: string
          studio_id?: string | null
          threshold?: number | null
          trigger_type?: string
        }
        Relationships: [
          {
            foreignKeyName: "achievement_definitions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "achievement_definitions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      ai_caps: {
        Row: {
          cap_cents: number
          capped_at: string | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          cap_cents?: number
          capped_at?: string | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          cap_cents?: number
          capped_at?: string | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "ai_caps_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_caps_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      ai_draft_usage: {
        Row: {
          created_at: string
          id: string
          input_tokens: number | null
          member_id: string | null
          model: string | null
          output_tokens: number | null
          situation: string | null
          staff_id: string | null
          studio_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          input_tokens?: number | null
          member_id?: string | null
          model?: string | null
          output_tokens?: number | null
          situation?: string | null
          staff_id?: string | null
          studio_id: string
        }
        Update: {
          created_at?: string
          id?: string
          input_tokens?: number | null
          member_id?: string | null
          model?: string | null
          output_tokens?: number | null
          situation?: string | null
          staff_id?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "ai_draft_usage_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_draft_usage_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_draft_usage_staff_id_fkey"
            columns: ["staff_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_draft_usage_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_draft_usage_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      ai_features: {
        Row: {
          effort: string | null
          feature: string
          label: string
          max_tokens: number
          model: string
          timeout_ms: number
        }
        Insert: {
          effort?: string | null
          feature: string
          label: string
          max_tokens: number
          model: string
          timeout_ms?: number
        }
        Update: {
          effort?: string | null
          feature?: string
          label?: string
          max_tokens?: number
          model?: string
          timeout_ms?: number
        }
        Relationships: [
          {
            foreignKeyName: "ai_features_model_fkey"
            columns: ["model"]
            isOneToOne: false
            referencedRelation: "ai_models"
            referencedColumns: ["model"]
          },
        ]
      }
      ai_insights: {
        Row: {
          action_payload: Json
          action_type: string
          actioned_at: string | null
          actioned_by: string | null
          created_at: string
          dismissed_at: string | null
          estimated_impact_cents: number | null
          for_date: string
          id: string
          input_snapshot: Json | null
          model: string | null
          observation: string
          prompt_version: string | null
          recommended_action: string
          severity: string
          status: Database["public"]["Enums"]["insight_status"]
          studio_id: string
          subject_id: string | null
          subject_type: string | null
          title: string
          type: string
          updated_at: string
          why_it_matters: string
        }
        Insert: {
          action_payload?: Json
          action_type: string
          actioned_at?: string | null
          actioned_by?: string | null
          created_at?: string
          dismissed_at?: string | null
          estimated_impact_cents?: number | null
          for_date: string
          id?: string
          input_snapshot?: Json | null
          model?: string | null
          observation: string
          prompt_version?: string | null
          recommended_action: string
          severity?: string
          status?: Database["public"]["Enums"]["insight_status"]
          studio_id: string
          subject_id?: string | null
          subject_type?: string | null
          title: string
          type: string
          updated_at?: string
          why_it_matters: string
        }
        Update: {
          action_payload?: Json
          action_type?: string
          actioned_at?: string | null
          actioned_by?: string | null
          created_at?: string
          dismissed_at?: string | null
          estimated_impact_cents?: number | null
          for_date?: string
          id?: string
          input_snapshot?: Json | null
          model?: string | null
          observation?: string
          prompt_version?: string | null
          recommended_action?: string
          severity?: string
          status?: Database["public"]["Enums"]["insight_status"]
          studio_id?: string
          subject_id?: string | null
          subject_type?: string | null
          title?: string
          type?: string
          updated_at?: string
          why_it_matters?: string
        }
        Relationships: [
          {
            foreignKeyName: "ai_insights_actioned_by_fkey"
            columns: ["actioned_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_insights_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_insights_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      ai_models: {
        Row: {
          input_usd: number
          model: string
          output_usd: number
          priced_on: string
        }
        Insert: {
          input_usd: number
          model: string
          output_usd: number
          priced_on?: string
        }
        Update: {
          input_usd?: number
          model?: string
          output_usd?: number
          priced_on?: string
        }
        Relationships: []
      }
      ai_usage_log: {
        Row: {
          cost_micros: number
          created_at: string
          error: string | null
          feature: string
          finished_at: string | null
          id: string
          input_tokens: number | null
          model: string
          net_request_id: number | null
          output_tokens: number | null
          status: string
          studio_id: string
        }
        Insert: {
          cost_micros?: number
          created_at?: string
          error?: string | null
          feature: string
          finished_at?: string | null
          id?: string
          input_tokens?: number | null
          model: string
          net_request_id?: number | null
          output_tokens?: number | null
          status?: string
          studio_id: string
        }
        Update: {
          cost_micros?: number
          created_at?: string
          error?: string | null
          feature?: string
          finished_at?: string | null
          id?: string
          input_tokens?: number | null
          model?: string
          net_request_id?: number | null
          output_tokens?: number | null
          status?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "ai_usage_log_feature_fkey"
            columns: ["feature"]
            isOneToOne: false
            referencedRelation: "ai_features"
            referencedColumns: ["feature"]
          },
          {
            foreignKeyName: "ai_usage_log_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_usage_log_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      announcement_dismissals: {
        Row: {
          announcement_id: string
          dismissed_at: string
          member_id: string
        }
        Insert: {
          announcement_id: string
          dismissed_at?: string
          member_id: string
        }
        Update: {
          announcement_id?: string
          dismissed_at?: string
          member_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "announcement_dismissals_announcement_id_fkey"
            columns: ["announcement_id"]
            isOneToOne: false
            referencedRelation: "announcements"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcement_dismissals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcement_dismissals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
        ]
      }
      announcements: {
        Row: {
          audience: string
          body: string
          created_at: string
          created_by: string | null
          ends_at: string | null
          id: string
          image_focus_x: number
          image_focus_y: number
          image_url: string | null
          kind: string
          link_label: string | null
          link_url: string | null
          notified_at: string | null
          pinned: boolean
          starts_at: string
          status: string
          studio_id: string
          title: string
          updated_at: string
        }
        Insert: {
          audience?: string
          body: string
          created_at?: string
          created_by?: string | null
          ends_at?: string | null
          id?: string
          image_focus_x?: number
          image_focus_y?: number
          image_url?: string | null
          kind?: string
          link_label?: string | null
          link_url?: string | null
          notified_at?: string | null
          pinned?: boolean
          starts_at?: string
          status?: string
          studio_id: string
          title: string
          updated_at?: string
        }
        Update: {
          audience?: string
          body?: string
          created_at?: string
          created_by?: string | null
          ends_at?: string | null
          id?: string
          image_focus_x?: number
          image_focus_y?: number
          image_url?: string | null
          kind?: string
          link_label?: string | null
          link_url?: string | null
          notified_at?: string | null
          pinned?: boolean
          starts_at?: string
          status?: string
          studio_id?: string
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "announcements_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      audit_logs: {
        Row: {
          action: string
          actor_user_id: string | null
          after: Json | null
          before: Json | null
          created_at: string
          entity_id: string | null
          entity_table: string
          id: string
          ip: unknown
          studio_id: string
        }
        Insert: {
          action: string
          actor_user_id?: string | null
          after?: Json | null
          before?: Json | null
          created_at?: string
          entity_id?: string | null
          entity_table: string
          id?: string
          ip?: unknown
          studio_id: string
        }
        Update: {
          action?: string
          actor_user_id?: string | null
          after?: Json | null
          before?: Json | null
          created_at?: string
          entity_id?: string | null
          entity_table?: string
          id?: string
          ip?: unknown
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "audit_logs_actor_user_id_fkey"
            columns: ["actor_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "audit_logs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "audit_logs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      auto_renew_invites: {
        Row: {
          closed_at: string | null
          created_at: string
          emailed_at: string | null
          member_id: string
          reason: string
          studio_id: string
        }
        Insert: {
          closed_at?: string | null
          created_at?: string
          emailed_at?: string | null
          member_id: string
          reason?: string
          studio_id: string
        }
        Update: {
          closed_at?: string | null
          created_at?: string
          emailed_at?: string | null
          member_id?: string
          reason?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "auto_renew_invites_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "auto_renew_invites_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "auto_renew_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "auto_renew_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      availability_submissions: {
        Row: {
          created_at: string
          created_by: string | null
          id: string
          instructor_id: string
          note: string | null
          period_start: string
          reviewed_at: string | null
          reviewed_by: string | null
          status: string
          studio_id: string
          submitted_at: string | null
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: string
          instructor_id: string
          note?: string | null
          period_start: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          studio_id: string
          submitted_at?: string | null
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: string
          instructor_id?: string
          note?: string | null
          period_start?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          status?: string
          studio_id?: string
          submitted_at?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "availability_submissions_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_submissions_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_submissions_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_submissions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "availability_submissions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      bestie_groups: {
        Row: {
          amount_cents: number
          cancelled_at: string | null
          cancelled_by: string | null
          created_at: string
          credit_used_cents: number
          credited_cents: number
          currency: string
          extra_paid_cents: number
          group_cents: number | null
          group_size: number
          headsup_at: string | null
          headsup_sent_at: string | null
          hold_until: string | null
          host_member_id: string | null
          id: string
          occurrence_id: string
          owed_cents: number
          paid_at: string | null
          pair_cents: number | null
          payment_id: string | null
          price_each_cents: number
          regular_cents: number | null
          released_seats: number
          reminder_at: string | null
          reminder_sent_at: string | null
          settle_kind: string | null
          settled_at: string | null
          settled_cents: number | null
          share_token: string | null
          source: string | null
          status: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          amount_cents: number
          cancelled_at?: string | null
          cancelled_by?: string | null
          created_at?: string
          credit_used_cents?: number
          credited_cents?: number
          currency: string
          extra_paid_cents?: number
          group_cents?: number | null
          group_size: number
          headsup_at?: string | null
          headsup_sent_at?: string | null
          hold_until?: string | null
          host_member_id?: string | null
          id?: string
          occurrence_id: string
          owed_cents?: number
          paid_at?: string | null
          pair_cents?: number | null
          payment_id?: string | null
          price_each_cents: number
          regular_cents?: number | null
          released_seats?: number
          reminder_at?: string | null
          reminder_sent_at?: string | null
          settle_kind?: string | null
          settled_at?: string | null
          settled_cents?: number | null
          share_token?: string | null
          source?: string | null
          status?: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          cancelled_at?: string | null
          cancelled_by?: string | null
          created_at?: string
          credit_used_cents?: number
          credited_cents?: number
          currency?: string
          extra_paid_cents?: number
          group_cents?: number | null
          group_size?: number
          headsup_at?: string | null
          headsup_sent_at?: string | null
          hold_until?: string | null
          host_member_id?: string | null
          id?: string
          occurrence_id?: string
          owed_cents?: number
          paid_at?: string | null
          pair_cents?: number | null
          payment_id?: string | null
          price_each_cents?: number
          regular_cents?: number | null
          released_seats?: number
          reminder_at?: string | null
          reminder_sent_at?: string | null
          settle_kind?: string | null
          settled_at?: string | null
          settled_cents?: number | null
          share_token?: string | null
          source?: string | null
          status?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "bestie_groups_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_groups_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_groups_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_groups_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_groups_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_groups_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      bestie_seats: {
        Row: {
          booking_id: string | null
          claimed_at: string | null
          created_at: string
          door_at: string | null
          door_by: string | null
          door_check: string | null
          group_id: string
          id: string
          is_host: boolean
          member_id: string | null
          seat_no: number
          studio_id: string
        }
        Insert: {
          booking_id?: string | null
          claimed_at?: string | null
          created_at?: string
          door_at?: string | null
          door_by?: string | null
          door_check?: string | null
          group_id: string
          id?: string
          is_host?: boolean
          member_id?: string | null
          seat_no: number
          studio_id: string
        }
        Update: {
          booking_id?: string | null
          claimed_at?: string | null
          created_at?: string
          door_at?: string | null
          door_by?: string | null
          door_check?: string | null
          group_id?: string
          id?: string
          is_host?: boolean
          member_id?: string | null
          seat_no?: number
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "bestie_seats_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: true
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_seats_group_id_fkey"
            columns: ["group_id"]
            isOneToOne: false
            referencedRelation: "bestie_groups"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_seats_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_seats_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_seats_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_seats_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      bestie_sources: {
        Row: {
          is_new: boolean
          member_id: string
          noted_at: string
          studio_id: string
          tag: string
        }
        Insert: {
          is_new?: boolean
          member_id: string
          noted_at?: string
          studio_id: string
          tag: string
        }
        Update: {
          is_new?: boolean
          member_id?: string
          noted_at?: string
          studio_id?: string
          tag?: string
        }
        Relationships: [
          {
            foreignKeyName: "bestie_sources_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_sources_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_sources_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bestie_sources_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      bookings: {
        Row: {
          booked_at: string
          brought_by_member_id: string | null
          cancelled_at: string | null
          cancelled_by: string | null
          confirmed_at: string | null
          created_at: string
          credit_entry_id: string | null
          fee_charged_cents: number
          free_cancel_until: string | null
          hold_reason: string | null
          hold_until: string | null
          id: string
          is_demo: boolean
          is_join: boolean
          is_late_cancel: boolean
          member_id: string
          membership_id: string | null
          no_show_at: string | null
          no_show_by: string | null
          occurrence_id: string
          overridden_rules: string[] | null
          override_reason: string | null
          payment_source: Database["public"]["Enums"]["payment_source"] | null
          provisional: boolean
          release_reason:
            | Database["public"]["Enums"]["booking_release_reason"]
            | null
          reservation_credit_covered: boolean
          reservation_fee_waived: boolean
          reservation_pay_at_studio: boolean
          reservation_pay_at_studio_at: string | null
          source: Database["public"]["Enums"]["booking_source"]
          status: Database["public"]["Enums"]["booking_status"]
          studio_id: string
          updated_at: string
          waitlist_position: number | null
        }
        Insert: {
          booked_at?: string
          brought_by_member_id?: string | null
          cancelled_at?: string | null
          cancelled_by?: string | null
          confirmed_at?: string | null
          created_at?: string
          credit_entry_id?: string | null
          fee_charged_cents?: number
          free_cancel_until?: string | null
          hold_reason?: string | null
          hold_until?: string | null
          id?: string
          is_demo?: boolean
          is_join?: boolean
          is_late_cancel?: boolean
          member_id: string
          membership_id?: string | null
          no_show_at?: string | null
          no_show_by?: string | null
          occurrence_id: string
          overridden_rules?: string[] | null
          override_reason?: string | null
          payment_source?: Database["public"]["Enums"]["payment_source"] | null
          provisional?: boolean
          release_reason?:
            | Database["public"]["Enums"]["booking_release_reason"]
            | null
          reservation_credit_covered?: boolean
          reservation_fee_waived?: boolean
          reservation_pay_at_studio?: boolean
          reservation_pay_at_studio_at?: string | null
          source?: Database["public"]["Enums"]["booking_source"]
          status?: Database["public"]["Enums"]["booking_status"]
          studio_id: string
          updated_at?: string
          waitlist_position?: number | null
        }
        Update: {
          booked_at?: string
          brought_by_member_id?: string | null
          cancelled_at?: string | null
          cancelled_by?: string | null
          confirmed_at?: string | null
          created_at?: string
          credit_entry_id?: string | null
          fee_charged_cents?: number
          free_cancel_until?: string | null
          hold_reason?: string | null
          hold_until?: string | null
          id?: string
          is_demo?: boolean
          is_join?: boolean
          is_late_cancel?: boolean
          member_id?: string
          membership_id?: string | null
          no_show_at?: string | null
          no_show_by?: string | null
          occurrence_id?: string
          overridden_rules?: string[] | null
          override_reason?: string | null
          payment_source?: Database["public"]["Enums"]["payment_source"] | null
          provisional?: boolean
          release_reason?:
            | Database["public"]["Enums"]["booking_release_reason"]
            | null
          reservation_credit_covered?: boolean
          reservation_fee_waived?: boolean
          reservation_pay_at_studio?: boolean
          reservation_pay_at_studio_at?: string | null
          source?: Database["public"]["Enums"]["booking_source"]
          status?: Database["public"]["Enums"]["booking_status"]
          studio_id?: string
          updated_at?: string
          waitlist_position?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "bookings_cancelled_by_fkey"
            columns: ["cancelled_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bookings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      buy_account_checks: {
        Row: {
          at: string
          email: string
          id: number
          studio_id: string
        }
        Insert: {
          at?: string
          email: string
          id?: number
          studio_id: string
        }
        Update: {
          at?: string
          email?: string
          id?: number
          studio_id?: string
        }
        Relationships: []
      }
      calendar_feed_cache: {
        Row: {
          computed_at: string
          payload: string
          token_hash: string
        }
        Insert: {
          computed_at?: string
          payload: string
          token_hash: string
        }
        Update: {
          computed_at?: string
          payload?: string
          token_hash?: string
        }
        Relationships: []
      }
      calendar_tokens: {
        Row: {
          created_at: string
          id: string
          instructor_id: string | null
          kind: string
          last_used_at: string | null
          member_id: string | null
          revoked_at: string | null
          studio_id: string
          token_hash: string
        }
        Insert: {
          created_at?: string
          id?: string
          instructor_id?: string | null
          kind: string
          last_used_at?: string | null
          member_id?: string | null
          revoked_at?: string | null
          studio_id: string
          token_hash: string
        }
        Update: {
          created_at?: string
          id?: string
          instructor_id?: string | null
          kind?: string
          last_used_at?: string | null
          member_id?: string | null
          revoked_at?: string | null
          studio_id?: string
          token_hash?: string
        }
        Relationships: [
          {
            foreignKeyName: "calendar_tokens_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "calendar_tokens_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "calendar_tokens_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "calendar_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "calendar_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      campaign_audiences: {
        Row: {
          cadence_weeks: number
          conditions: Json
          created_at: string
          created_by: string | null
          id: string
          is_demo: boolean
          max_weekly: number | null
          monthly_cap: number | null
          monthly_key: string | null
          monthly_mode: string
          name: string
          priority: number
          send_dow: number
          send_time: string
          status: string
          studio_id: string
          template_keys: string[]
          updated_at: string
        }
        Insert: {
          cadence_weeks?: number
          conditions?: Json
          created_at?: string
          created_by?: string | null
          id?: string
          is_demo?: boolean
          max_weekly?: number | null
          monthly_cap?: number | null
          monthly_key?: string | null
          monthly_mode?: string
          name: string
          priority?: number
          send_dow: number
          send_time?: string
          status?: string
          studio_id: string
          template_keys: string[]
          updated_at?: string
        }
        Update: {
          cadence_weeks?: number
          conditions?: Json
          created_at?: string
          created_by?: string | null
          id?: string
          is_demo?: boolean
          max_weekly?: number | null
          monthly_cap?: number | null
          monthly_key?: string | null
          monthly_mode?: string
          name?: string
          priority?: number
          send_dow?: number
          send_time?: string
          status?: string
          studio_id?: string
          template_keys?: string[]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaign_audiences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_audiences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      campaign_recipients: {
        Row: {
          campaign_id: string
          member_id: string
          notification_id: string | null
        }
        Insert: {
          campaign_id: string
          member_id: string
          notification_id?: string | null
        }
        Update: {
          campaign_id?: string
          member_id?: string
          notification_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "campaign_recipients_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_recipients_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_recipients_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_recipients_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
        ]
      }
      campaign_sends: {
        Row: {
          audience_id: string
          booked_at: string | null
          bought_at: string | null
          created_at: string
          id: string
          member_id: string
          notification_id: string | null
          studio_id: string
          template_key: string
          week_index: number
        }
        Insert: {
          audience_id: string
          booked_at?: string | null
          bought_at?: string | null
          created_at?: string
          id?: string
          member_id: string
          notification_id?: string | null
          studio_id: string
          template_key: string
          week_index: number
        }
        Update: {
          audience_id?: string
          booked_at?: string | null
          bought_at?: string | null
          created_at?: string
          id?: string
          member_id?: string
          notification_id?: string | null
          studio_id?: string
          template_key?: string
          week_index?: number
        }
        Relationships: [
          {
            foreignKeyName: "campaign_sends_audience_id_fkey"
            columns: ["audience_id"]
            isOneToOne: false
            referencedRelation: "campaign_audiences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_sends_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_sends_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaign_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      campaigns: {
        Row: {
          audience: Json
          body: string
          body_html: string | null
          body_text: string | null
          created_at: string
          created_by: string | null
          draft_fallback: string | null
          drafted_by_ai: boolean
          id: string
          picked_group: string | null
          recipient_count: number
          scheduled_for: string | null
          sent_at: string | null
          status: string
          studio_id: string
          subject: string
          updated_at: string
        }
        Insert: {
          audience?: Json
          body?: string
          body_html?: string | null
          body_text?: string | null
          created_at?: string
          created_by?: string | null
          draft_fallback?: string | null
          drafted_by_ai?: boolean
          id?: string
          picked_group?: string | null
          recipient_count?: number
          scheduled_for?: string | null
          sent_at?: string | null
          status?: string
          studio_id: string
          subject?: string
          updated_at?: string
        }
        Update: {
          audience?: Json
          body?: string
          body_html?: string | null
          body_text?: string | null
          created_at?: string
          created_by?: string | null
          draft_fallback?: string | null
          drafted_by_ai?: boolean
          id?: string
          picked_group?: string | null
          recipient_count?: number
          scheduled_for?: string | null
          sent_at?: string | null
          status?: string
          studio_id?: string
          subject?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "campaigns_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaigns_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "campaigns_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      challenge_participants: {
        Row: {
          audience: Database["public"]["Enums"]["challenge_audience"]
          challenge_id: string
          completed_at: string | null
          created_at: string
          goal_value: number
          id: string
          instructor_id: string | null
          joined_at: string
          last_progress_at: string | null
          member_id: string | null
          progress: number
          rank: number | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          audience: Database["public"]["Enums"]["challenge_audience"]
          challenge_id: string
          completed_at?: string | null
          created_at?: string
          goal_value: number
          id?: string
          instructor_id?: string | null
          joined_at?: string
          last_progress_at?: string | null
          member_id?: string | null
          progress?: number
          rank?: number | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          challenge_id?: string
          completed_at?: string | null
          created_at?: string
          goal_value?: number
          id?: string
          instructor_id?: string | null
          joined_at?: string
          last_progress_at?: string | null
          member_id?: string | null
          progress?: number
          rank?: number | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenge_participants_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      challenge_progress_events: {
        Row: {
          booking_id: string | null
          challenge_id: string
          created_at: string
          delta: number
          id: string
          instructor_id: string | null
          member_id: string | null
          occurred_at: string
          occurrence_id: string | null
          studio_id: string
        }
        Insert: {
          booking_id?: string | null
          challenge_id: string
          created_at?: string
          delta: number
          id?: string
          instructor_id?: string | null
          member_id?: string | null
          occurred_at: string
          occurrence_id?: string | null
          studio_id: string
        }
        Update: {
          booking_id?: string | null
          challenge_id?: string
          created_at?: string
          delta?: number
          id?: string
          instructor_id?: string | null
          member_id?: string | null
          occurred_at?: string
          occurrence_id?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenge_progress_events_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_progress_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      challenge_rewards: {
        Row: {
          challenge_id: string
          created_at: string
          give_reason: string | null
          given_at: string
          given_by: string | null
          id: string
          member_id: string
          membership_id: string | null
          participant_id: string
          status: string
          studio_id: string
          take_back_reason: string | null
          taken_back_at: string | null
          taken_back_by: string | null
          updated_at: string
        }
        Insert: {
          challenge_id: string
          created_at?: string
          give_reason?: string | null
          given_at?: string
          given_by?: string | null
          id?: string
          member_id: string
          membership_id?: string | null
          participant_id: string
          status?: string
          studio_id: string
          take_back_reason?: string | null
          taken_back_at?: string | null
          taken_back_by?: string | null
          updated_at?: string
        }
        Update: {
          challenge_id?: string
          created_at?: string
          give_reason?: string | null
          given_at?: string
          given_by?: string | null
          id?: string
          member_id?: string
          membership_id?: string | null
          participant_id?: string
          status?: string
          studio_id?: string
          take_back_reason?: string | null
          taken_back_at?: string | null
          taken_back_by?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenge_rewards_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_given_by_fkey"
            columns: ["given_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_participant_id_fkey"
            columns: ["participant_id"]
            isOneToOne: true
            referencedRelation: "challenge_participants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_rewards_taken_back_by_fkey"
            columns: ["taken_back_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      challenge_templates: {
        Row: {
          audience: Database["public"]["Enums"]["challenge_audience"]
          created_at: string
          description: string | null
          duration_days: number
          goal_value: number
          id: string
          reward_description: string | null
          studio_id: string | null
          title: string
          type: Database["public"]["Enums"]["challenge_type"]
        }
        Insert: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          created_at?: string
          description?: string | null
          duration_days: number
          goal_value: number
          id?: string
          reward_description?: string | null
          studio_id?: string | null
          title: string
          type: Database["public"]["Enums"]["challenge_type"]
        }
        Update: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          created_at?: string
          description?: string | null
          duration_days?: number
          goal_value?: number
          id?: string
          reward_description?: string | null
          studio_id?: string | null
          title?: string
          type?: Database["public"]["Enums"]["challenge_type"]
        }
        Relationships: [
          {
            foreignKeyName: "challenge_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      challenges: {
        Row: {
          audience: Database["public"]["Enums"]["challenge_audience"]
          auto_enrol: boolean
          class_type_ids: Json
          cover_image_focus_x: number
          cover_image_focus_y: number
          cover_image_url: string | null
          created_at: string
          created_by: string | null
          description: string | null
          ends_on: string
          goal_value: number
          id: string
          join_deadline: string
          leaderboard_enabled: boolean
          reward_classes: number
          reward_description: string | null
          reward_first_day: string | null
          reward_kind: string
          reward_last_day: string | null
          reward_plan_id: string | null
          starts_on: string
          status: Database["public"]["Enums"]["challenge_status"]
          studio_id: string
          template_id: string | null
          title: string
          type: Database["public"]["Enums"]["challenge_type"]
          updated_at: string
        }
        Insert: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          auto_enrol?: boolean
          class_type_ids?: Json
          cover_image_focus_x?: number
          cover_image_focus_y?: number
          cover_image_url?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          ends_on: string
          goal_value: number
          id?: string
          join_deadline: string
          leaderboard_enabled?: boolean
          reward_classes?: number
          reward_description?: string | null
          reward_first_day?: string | null
          reward_kind?: string
          reward_last_day?: string | null
          reward_plan_id?: string | null
          starts_on: string
          status?: Database["public"]["Enums"]["challenge_status"]
          studio_id: string
          template_id?: string | null
          title: string
          type: Database["public"]["Enums"]["challenge_type"]
          updated_at?: string
        }
        Update: {
          audience?: Database["public"]["Enums"]["challenge_audience"]
          auto_enrol?: boolean
          class_type_ids?: Json
          cover_image_focus_x?: number
          cover_image_focus_y?: number
          cover_image_url?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          ends_on?: string
          goal_value?: number
          id?: string
          join_deadline?: string
          leaderboard_enabled?: boolean
          reward_classes?: number
          reward_description?: string | null
          reward_first_day?: string | null
          reward_kind?: string
          reward_last_day?: string | null
          reward_plan_id?: string | null
          starts_on?: string
          status?: Database["public"]["Enums"]["challenge_status"]
          studio_id?: string
          template_id?: string | null
          title?: string
          type?: Database["public"]["Enums"]["challenge_type"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenges_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenges_reward_plan_id_fkey"
            columns: ["reward_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenges_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenges_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenges_template_id_fkey"
            columns: ["template_id"]
            isOneToOne: false
            referencedRelation: "challenge_templates"
            referencedColumns: ["id"]
          },
        ]
      }
      check_ins: {
        Row: {
          accuracy_m: number | null
          booking_id: string | null
          checked_in_at: string
          checked_in_by: string | null
          created_at: string
          distance_m: number | null
          id: string
          import_id: string | null
          is_demo: boolean
          member_id: string
          method: Database["public"]["Enums"]["checkin_method"]
          occurrence_id: string | null
          studio_id: string
        }
        Insert: {
          accuracy_m?: number | null
          booking_id?: string | null
          checked_in_at?: string
          checked_in_by?: string | null
          created_at?: string
          distance_m?: number | null
          id?: string
          import_id?: string | null
          is_demo?: boolean
          member_id: string
          method: Database["public"]["Enums"]["checkin_method"]
          occurrence_id?: string | null
          studio_id: string
        }
        Update: {
          accuracy_m?: number | null
          booking_id?: string | null
          checked_in_at?: string
          checked_in_by?: string | null
          created_at?: string
          distance_m?: number | null
          id?: string
          import_id?: string | null
          is_demo?: boolean
          member_id?: string
          method?: Database["public"]["Enums"]["checkin_method"]
          occurrence_id?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "check_ins_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: true
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_checked_in_by_fkey"
            columns: ["checked_in_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_import_id_fkey"
            columns: ["import_id"]
            isOneToOne: false
            referencedRelation: "imports"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "check_ins_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      checkout_rescues: {
        Row: {
          created_at: string
          email: string | null
          item_key: string | null
          kind: string | null
          notification_id: string | null
          outcome: string
          purchase_id: string
          reason: string | null
          studio_id: string
        }
        Insert: {
          created_at?: string
          email?: string | null
          item_key?: string | null
          kind?: string | null
          notification_id?: string | null
          outcome: string
          purchase_id: string
          reason?: string | null
          studio_id: string
        }
        Update: {
          created_at?: string
          email?: string | null
          item_key?: string | null
          kind?: string | null
          notification_id?: string | null
          outcome?: string
          purchase_id?: string
          reason?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "checkout_rescues_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "checkout_rescues_purchase_id_fkey"
            columns: ["purchase_id"]
            isOneToOne: true
            referencedRelation: "xendit_purchases"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "checkout_rescues_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "checkout_rescues_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      class_occurrences: {
        Row: {
          assigned_by: string | null
          assignment_confirmed_at: string | null
          assignment_confirmed_by: string | null
          assignment_requested_at: string | null
          attendance_finalised_at: string | null
          booked_at_cutoff: number | null
          booked_at_start: number | null
          booked_count: number
          cancellation_cause:
            | Database["public"]["Enums"]["cancellation_cause"]
            | null
          cancellation_pays: boolean | null
          cancellation_reason: string | null
          cancelled_at: string | null
          capacity: number
          class_type_id: string | null
          committed_at: string | null
          core_min_bookings: number | null
          core_reached_minimum_at: string | null
          created_at: string
          creator_campaign_id: string | null
          creator_tier_saved: Json | null
          day_tier_saved: Json | null
          description: string | null
          ends_at: string
          flex: boolean
          flex_reached_minimum_at: string | null
          free_first_override: string | null
          guarantee_tier: Database["public"]["Enums"]["guarantee_tier"] | null
          held_open_anchor_id: string | null
          held_open_until: string | null
          hidden_from_members: boolean
          id: string
          instructor_checked_in_at: string | null
          instructor_checked_in_by: string | null
          instructor_confirmed_at: string | null
          instructor_id: string | null
          instructor_notes: string | null
          is_demo: boolean
          is_exception: boolean
          is_private: boolean
          location_id: string
          minimum_bookings: number | null
          name: string
          private_type_id: string | null
          reopened_at: string | null
          replaces_occurrence_id: string | null
          room_id: string | null
          series_id: string | null
          series_slot_at: string | null
          shift_alert_sent_at: string | null
          shift_opened_at: string | null
          staffing: Database["public"]["Enums"]["staffing_state"]
          starts_at: string
          status: Database["public"]["Enums"]["occurrence_status"]
          studio_id: string
          substitute_for: string | null
          unrecorded_resolved_at: string | null
          unrecorded_resolved_by: string | null
          unrecorded_resolved_choice: string | null
          updated_at: string
          waitlist_count: number
        }
        Insert: {
          assigned_by?: string | null
          assignment_confirmed_at?: string | null
          assignment_confirmed_by?: string | null
          assignment_requested_at?: string | null
          attendance_finalised_at?: string | null
          booked_at_cutoff?: number | null
          booked_at_start?: number | null
          booked_count?: number
          cancellation_cause?:
            | Database["public"]["Enums"]["cancellation_cause"]
            | null
          cancellation_pays?: boolean | null
          cancellation_reason?: string | null
          cancelled_at?: string | null
          capacity: number
          class_type_id?: string | null
          committed_at?: string | null
          core_min_bookings?: number | null
          core_reached_minimum_at?: string | null
          created_at?: string
          creator_campaign_id?: string | null
          creator_tier_saved?: Json | null
          day_tier_saved?: Json | null
          description?: string | null
          ends_at: string
          flex?: boolean
          flex_reached_minimum_at?: string | null
          free_first_override?: string | null
          guarantee_tier?: Database["public"]["Enums"]["guarantee_tier"] | null
          held_open_anchor_id?: string | null
          held_open_until?: string | null
          hidden_from_members?: boolean
          id?: string
          instructor_checked_in_at?: string | null
          instructor_checked_in_by?: string | null
          instructor_confirmed_at?: string | null
          instructor_id?: string | null
          instructor_notes?: string | null
          is_demo?: boolean
          is_exception?: boolean
          is_private?: boolean
          location_id: string
          minimum_bookings?: number | null
          name: string
          private_type_id?: string | null
          reopened_at?: string | null
          replaces_occurrence_id?: string | null
          room_id?: string | null
          series_id?: string | null
          series_slot_at?: string | null
          shift_alert_sent_at?: string | null
          shift_opened_at?: string | null
          staffing?: Database["public"]["Enums"]["staffing_state"]
          starts_at: string
          status?: Database["public"]["Enums"]["occurrence_status"]
          studio_id: string
          substitute_for?: string | null
          unrecorded_resolved_at?: string | null
          unrecorded_resolved_by?: string | null
          unrecorded_resolved_choice?: string | null
          updated_at?: string
          waitlist_count?: number
        }
        Update: {
          assigned_by?: string | null
          assignment_confirmed_at?: string | null
          assignment_confirmed_by?: string | null
          assignment_requested_at?: string | null
          attendance_finalised_at?: string | null
          booked_at_cutoff?: number | null
          booked_at_start?: number | null
          booked_count?: number
          cancellation_cause?:
            | Database["public"]["Enums"]["cancellation_cause"]
            | null
          cancellation_pays?: boolean | null
          cancellation_reason?: string | null
          cancelled_at?: string | null
          capacity?: number
          class_type_id?: string | null
          committed_at?: string | null
          core_min_bookings?: number | null
          core_reached_minimum_at?: string | null
          created_at?: string
          creator_campaign_id?: string | null
          creator_tier_saved?: Json | null
          day_tier_saved?: Json | null
          description?: string | null
          ends_at?: string
          flex?: boolean
          flex_reached_minimum_at?: string | null
          free_first_override?: string | null
          guarantee_tier?: Database["public"]["Enums"]["guarantee_tier"] | null
          held_open_anchor_id?: string | null
          held_open_until?: string | null
          hidden_from_members?: boolean
          id?: string
          instructor_checked_in_at?: string | null
          instructor_checked_in_by?: string | null
          instructor_confirmed_at?: string | null
          instructor_id?: string | null
          instructor_notes?: string | null
          is_demo?: boolean
          is_exception?: boolean
          is_private?: boolean
          location_id?: string
          minimum_bookings?: number | null
          name?: string
          private_type_id?: string | null
          reopened_at?: string | null
          replaces_occurrence_id?: string | null
          room_id?: string | null
          series_id?: string | null
          series_slot_at?: string | null
          shift_alert_sent_at?: string | null
          shift_opened_at?: string | null
          staffing?: Database["public"]["Enums"]["staffing_state"]
          starts_at?: string
          status?: Database["public"]["Enums"]["occurrence_status"]
          studio_id?: string
          substitute_for?: string | null
          unrecorded_resolved_at?: string | null
          unrecorded_resolved_by?: string | null
          unrecorded_resolved_choice?: string | null
          updated_at?: string
          waitlist_count?: number
        }
        Relationships: [
          {
            foreignKeyName: "class_occurrences_assigned_by_fkey"
            columns: ["assigned_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_class_type_id_fkey"
            columns: ["class_type_id"]
            isOneToOne: false
            referencedRelation: "class_types"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_creator_campaign_id_fkey"
            columns: ["creator_campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_held_open_anchor_id_fkey"
            columns: ["held_open_anchor_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_location_id_fkey"
            columns: ["location_id"]
            isOneToOne: false
            referencedRelation: "locations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_private_type_id_fkey"
            columns: ["private_type_id"]
            isOneToOne: false
            referencedRelation: "private_session_types"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_replaces_occurrence_id_fkey"
            columns: ["replaces_occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_room_id_fkey"
            columns: ["room_id"]
            isOneToOne: false
            referencedRelation: "rooms"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "class_series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_occurrences_substitute_for_fkey"
            columns: ["substitute_for"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
        ]
      }
      class_series: {
        Row: {
          booking_window_days: number | null
          capacity: number
          class_type_id: string | null
          core_cutoff_hours: number | null
          core_min_bookings: number | null
          created_at: string
          created_by: string | null
          description: string | null
          difficulty: string | null
          duration_minutes: number
          ends_on: string | null
          flex: boolean
          free_first_allowed: boolean
          guarantee_tier: Database["public"]["Enums"]["guarantee_tier"]
          id: string
          instructor_id: string | null
          is_demo: boolean
          location_id: string
          minimum_bookings: number | null
          name: string
          room_id: string | null
          rrule: string
          starts_on: string
          status: Database["public"]["Enums"]["series_status"]
          studio_id: string
          tier_from: string | null
          time_of_day: string
          updated_at: string
        }
        Insert: {
          booking_window_days?: number | null
          capacity: number
          class_type_id?: string | null
          core_cutoff_hours?: number | null
          core_min_bookings?: number | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          difficulty?: string | null
          duration_minutes: number
          ends_on?: string | null
          flex?: boolean
          free_first_allowed?: boolean
          guarantee_tier?: Database["public"]["Enums"]["guarantee_tier"]
          id?: string
          instructor_id?: string | null
          is_demo?: boolean
          location_id: string
          minimum_bookings?: number | null
          name: string
          room_id?: string | null
          rrule: string
          starts_on: string
          status?: Database["public"]["Enums"]["series_status"]
          studio_id: string
          tier_from?: string | null
          time_of_day: string
          updated_at?: string
        }
        Update: {
          booking_window_days?: number | null
          capacity?: number
          class_type_id?: string | null
          core_cutoff_hours?: number | null
          core_min_bookings?: number | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          difficulty?: string | null
          duration_minutes?: number
          ends_on?: string | null
          flex?: boolean
          free_first_allowed?: boolean
          guarantee_tier?: Database["public"]["Enums"]["guarantee_tier"]
          id?: string
          instructor_id?: string | null
          is_demo?: boolean
          location_id?: string
          minimum_bookings?: number | null
          name?: string
          room_id?: string | null
          rrule?: string
          starts_on?: string
          status?: Database["public"]["Enums"]["series_status"]
          studio_id?: string
          tier_from?: string | null
          time_of_day?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "class_series_class_type_id_fkey"
            columns: ["class_type_id"]
            isOneToOne: false
            referencedRelation: "class_types"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_location_id_fkey"
            columns: ["location_id"]
            isOneToOne: false
            referencedRelation: "locations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_room_id_fkey"
            columns: ["room_id"]
            isOneToOne: false
            referencedRelation: "rooms"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_series_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      class_types: {
        Row: {
          burn_rate: number | null
          color: string | null
          created_at: string
          default_capacity: number
          description: string | null
          difficulty: string | null
          duration_minutes: number
          id: string
          image_focus_x: number
          image_focus_y: number
          image_url: string | null
          is_demo: boolean
          name: string
          session_kind: Database["public"]["Enums"]["session_kind"]
          status: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          burn_rate?: number | null
          color?: string | null
          created_at?: string
          default_capacity: number
          description?: string | null
          difficulty?: string | null
          duration_minutes: number
          id?: string
          image_focus_x?: number
          image_focus_y?: number
          image_url?: string | null
          is_demo?: boolean
          name: string
          session_kind?: Database["public"]["Enums"]["session_kind"]
          status?: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          burn_rate?: number | null
          color?: string | null
          created_at?: string
          default_capacity?: number
          description?: string | null
          difficulty?: string | null
          duration_minutes?: number
          id?: string
          image_focus_x?: number
          image_focus_y?: number
          image_url?: string | null
          is_demo?: boolean
          name?: string
          session_kind?: Database["public"]["Enums"]["session_kind"]
          status?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "class_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      cover_requests: {
        Row: {
          asked_instructor_id: string | null
          covered_by: string | null
          created_at: string
          decided_at: string | null
          decided_by: string | null
          decision_note: string | null
          escalated_at: string | null
          id: string
          instructor_id: string
          occurrence_id: string
          reason: string | null
          requested_at: string
          resolution: string | null
          status: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          asked_instructor_id?: string | null
          covered_by?: string | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decision_note?: string | null
          escalated_at?: string | null
          id?: string
          instructor_id: string
          occurrence_id: string
          reason?: string | null
          requested_at?: string
          resolution?: string | null
          status?: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          asked_instructor_id?: string | null
          covered_by?: string | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decision_note?: string | null
          escalated_at?: string | null
          id?: string
          instructor_id?: string
          occurrence_id?: string
          reason?: string | null
          requested_at?: string
          resolution?: string | null
          status?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "cover_requests_asked_instructor_id_fkey"
            columns: ["asked_instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_covered_by_fkey"
            columns: ["covered_by"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "cover_requests_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_applicants: {
        Row: {
          applied_at: string | null
          campaign_id: string
          collab_style: string | null
          created_at: string
          decision: string | null
          decision_at: string | null
          decision_by: string | null
          decision_round: string | null
          eligibility_override: boolean | null
          eligibility_reason: string | null
          email: string | null
          emails_off_at: string | null
          follower_count: number | null
          id: string
          instagram_handle: string | null
          instagram_raw: string | null
          invite_count: number
          invited_at: string | null
          invited_by: string | null
          member_id: string | null
          name: string
          needs_review: boolean
          notes: string | null
          prize_membership_id: string | null
          prize_withdrawn_at: string | null
          prize_withdrawn_by: string | null
          prize_withdrawn_note: string | null
          review_reason: string | null
          round_override: string | null
          round_override_from: string | null
          sample_link: string | null
          source: string
          studio_id: string
          tryout_membership_id: string | null
          unsubscribe_token: string
        }
        Insert: {
          applied_at?: string | null
          campaign_id: string
          collab_style?: string | null
          created_at?: string
          decision?: string | null
          decision_at?: string | null
          decision_by?: string | null
          decision_round?: string | null
          eligibility_override?: boolean | null
          eligibility_reason?: string | null
          email?: string | null
          emails_off_at?: string | null
          follower_count?: number | null
          id?: string
          instagram_handle?: string | null
          instagram_raw?: string | null
          invite_count?: number
          invited_at?: string | null
          invited_by?: string | null
          member_id?: string | null
          name?: string
          needs_review?: boolean
          notes?: string | null
          prize_membership_id?: string | null
          prize_withdrawn_at?: string | null
          prize_withdrawn_by?: string | null
          prize_withdrawn_note?: string | null
          review_reason?: string | null
          round_override?: string | null
          round_override_from?: string | null
          sample_link?: string | null
          source?: string
          studio_id: string
          tryout_membership_id?: string | null
          unsubscribe_token?: string
        }
        Update: {
          applied_at?: string | null
          campaign_id?: string
          collab_style?: string | null
          created_at?: string
          decision?: string | null
          decision_at?: string | null
          decision_by?: string | null
          decision_round?: string | null
          eligibility_override?: boolean | null
          eligibility_reason?: string | null
          email?: string | null
          emails_off_at?: string | null
          follower_count?: number | null
          id?: string
          instagram_handle?: string | null
          instagram_raw?: string | null
          invite_count?: number
          invited_at?: string | null
          invited_by?: string | null
          member_id?: string | null
          name?: string
          needs_review?: boolean
          notes?: string | null
          prize_membership_id?: string | null
          prize_withdrawn_at?: string | null
          prize_withdrawn_by?: string | null
          prize_withdrawn_note?: string | null
          review_reason?: string | null
          round_override?: string | null
          round_override_from?: string | null
          sample_link?: string | null
          source?: string
          studio_id?: string
          tryout_membership_id?: string | null
          unsubscribe_token?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_applicants_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_prize_membership_id_fkey"
            columns: ["prize_membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_applicants_tryout_membership_id_fkey"
            columns: ["tryout_membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_campaigns: {
        Row: {
          created_at: string
          created_by: string | null
          creator_min_bookings: number
          deliverables: string[]
          free_classes: number
          id: string
          insights_days: number
          judge_user_ids: string[]
          links_only_from: string
          monthly_cap: number
          name: string
          not_selected_promo_id: string | null
          posting_days: number
          prize_classes: number
          prize_plan_id: string | null
          prize_validity_days: number
          rights_text: string | null
          rubric: Json
          selection_day: number
          status: string
          studio_id: string
          tryout_plan_id: string | null
          updated_at: string
          winners_per_round: number
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          creator_min_bookings?: number
          deliverables?: string[]
          free_classes?: number
          id?: string
          insights_days?: number
          judge_user_ids?: string[]
          links_only_from?: string
          monthly_cap?: number
          name: string
          not_selected_promo_id?: string | null
          posting_days?: number
          prize_classes?: number
          prize_plan_id?: string | null
          prize_validity_days?: number
          rights_text?: string | null
          rubric?: Json
          selection_day?: number
          status?: string
          studio_id: string
          tryout_plan_id?: string | null
          updated_at?: string
          winners_per_round?: number
        }
        Update: {
          created_at?: string
          created_by?: string | null
          creator_min_bookings?: number
          deliverables?: string[]
          free_classes?: number
          id?: string
          insights_days?: number
          judge_user_ids?: string[]
          links_only_from?: string
          monthly_cap?: number
          name?: string
          not_selected_promo_id?: string | null
          posting_days?: number
          prize_classes?: number
          prize_plan_id?: string | null
          prize_validity_days?: number
          rights_text?: string | null
          rubric?: Json
          selection_day?: number
          status?: string
          studio_id?: string
          tryout_plan_id?: string | null
          updated_at?: string
          winners_per_round?: number
        }
        Relationships: [
          {
            foreignKeyName: "creator_campaigns_not_selected_promo_id_fkey"
            columns: ["not_selected_promo_id"]
            isOneToOne: false
            referencedRelation: "promo_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_campaigns_prize_plan_id_fkey"
            columns: ["prize_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_campaigns_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_campaigns_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_campaigns_tryout_plan_id_fkey"
            columns: ["tryout_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_deliverables: {
        Row: {
          added_at: string | null
          added_by: string | null
          applicant_id: string
          campaign_id: string
          created_at: string
          first_submitted_at: string | null
          fix_note: string | null
          fix_requested_at: string | null
          fix_requested_by: string | null
          id: string
          kind: string
          likes: number | null
          post_url: string | null
          reach: number | null
          reel_url: string | null
          saves: number | null
          shares: number | null
          studio_id: string
          updated_at: string
          views: number | null
        }
        Insert: {
          added_at?: string | null
          added_by?: string | null
          applicant_id: string
          campaign_id: string
          created_at?: string
          first_submitted_at?: string | null
          fix_note?: string | null
          fix_requested_at?: string | null
          fix_requested_by?: string | null
          id?: string
          kind: string
          likes?: number | null
          post_url?: string | null
          reach?: number | null
          reel_url?: string | null
          saves?: number | null
          shares?: number | null
          studio_id: string
          updated_at?: string
          views?: number | null
        }
        Update: {
          added_at?: string | null
          added_by?: string | null
          applicant_id?: string
          campaign_id?: string
          created_at?: string
          first_submitted_at?: string | null
          fix_note?: string | null
          fix_requested_at?: string | null
          fix_requested_by?: string | null
          id?: string
          kind?: string
          likes?: number | null
          post_url?: string | null
          reach?: number | null
          reel_url?: string | null
          saves?: number | null
          shares?: number | null
          studio_id?: string
          updated_at?: string
          views?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "creator_deliverables_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_deliverables_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_deliverables_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_deliverables_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_invite_tokens: {
        Row: {
          applicant_id: string
          created_at: string
          studio_id: string
          token_sha256: string
        }
        Insert: {
          applicant_id: string
          created_at?: string
          studio_id: string
          token_sha256: string
        }
        Update: {
          applicant_id?: string
          created_at?: string
          studio_id?: string
          token_sha256?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_invite_tokens_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_invite_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_invite_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_message_recipients: {
        Row: {
          applicant_id: string
          created_at: string
          message_id: string
          notification_id: string | null
          skipped: string | null
          studio_id: string
        }
        Insert: {
          applicant_id: string
          created_at?: string
          message_id: string
          notification_id?: string | null
          skipped?: string | null
          studio_id: string
        }
        Update: {
          applicant_id?: string
          created_at?: string
          message_id?: string
          notification_id?: string | null
          skipped?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_message_recipients_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_message_recipients_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: false
            referencedRelation: "creator_messages"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_message_recipients_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_message_recipients_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_message_recipients_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_messages: {
        Row: {
          applicant_ids: string[]
          audience: string
          body: string
          body_html: string | null
          body_text: string | null
          campaign_id: string
          created_at: string
          created_by: string | null
          id: string
          month: string | null
          push_line: string | null
          recipient_count: number
          sent_at: string | null
          sent_by: string | null
          skipped_count: number
          status: string
          studio_id: string
          subject: string
          updated_at: string
        }
        Insert: {
          applicant_ids?: string[]
          audience?: string
          body?: string
          body_html?: string | null
          body_text?: string | null
          campaign_id: string
          created_at?: string
          created_by?: string | null
          id?: string
          month?: string | null
          push_line?: string | null
          recipient_count?: number
          sent_at?: string | null
          sent_by?: string | null
          skipped_count?: number
          status?: string
          studio_id: string
          subject?: string
          updated_at?: string
        }
        Update: {
          applicant_ids?: string[]
          audience?: string
          body?: string
          body_html?: string | null
          body_text?: string | null
          campaign_id?: string
          created_at?: string
          created_by?: string | null
          id?: string
          month?: string | null
          push_line?: string | null
          recipient_count?: number
          sent_at?: string | null
          sent_by?: string | null
          skipped_count?: number
          status?: string
          studio_id?: string
          subject?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_messages_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_post_readings: {
        Row: {
          applicant_id: string
          campaign_id: string
          comments: number | null
          created_at: string
          entered_by: string | null
          id: string
          likes: number | null
          parts: Json
          post_key: string
          posted_at: string | null
          read_at: string
          reason: string | null
          reposts: number | null
          run_id: string | null
          shares: number | null
          source: string
          status: string
          studio_id: string
          superseded_at: string | null
          url: string
          views: number | null
        }
        Insert: {
          applicant_id: string
          campaign_id: string
          comments?: number | null
          created_at?: string
          entered_by?: string | null
          id?: string
          likes?: number | null
          parts?: Json
          post_key: string
          posted_at?: string | null
          read_at?: string
          reason?: string | null
          reposts?: number | null
          run_id?: string | null
          shares?: number | null
          source: string
          status: string
          studio_id: string
          superseded_at?: string | null
          url: string
          views?: number | null
        }
        Update: {
          applicant_id?: string
          campaign_id?: string
          comments?: number | null
          created_at?: string
          entered_by?: string | null
          id?: string
          likes?: number | null
          parts?: Json
          post_key?: string
          posted_at?: string | null
          read_at?: string
          reason?: string | null
          reposts?: number | null
          run_id?: string | null
          shares?: number | null
          source?: string
          status?: string
          studio_id?: string
          superseded_at?: string | null
          url?: string
          views?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "creator_post_readings_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_post_readings_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_post_readings_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "creator_read_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_post_readings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_post_readings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_read_jobs: {
        Row: {
          asked_at: string | null
          created_at: string
          id: string
          items: Json
          net_request_id: number | null
          note: string | null
          outside_run_id: string | null
          reader: string
          run_id: string
          state: string
          studio_id: string
        }
        Insert: {
          asked_at?: string | null
          created_at?: string
          id?: string
          items: Json
          net_request_id?: number | null
          note?: string | null
          outside_run_id?: string | null
          reader: string
          run_id: string
          state?: string
          studio_id: string
        }
        Update: {
          asked_at?: string | null
          created_at?: string
          id?: string
          items?: Json
          net_request_id?: number | null
          note?: string | null
          outside_run_id?: string | null
          reader?: string
          run_id?: string
          state?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_read_jobs_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "creator_read_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_read_jobs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_read_jobs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_read_runs: {
        Row: {
          finished_at: string | null
          id: string
          kind: string
          note: string | null
          requested_by: string | null
          run_date: string
          started_at: string
          status: string
          studio_id: string
        }
        Insert: {
          finished_at?: string | null
          id?: string
          kind: string
          note?: string | null
          requested_by?: string | null
          run_date: string
          started_at?: string
          status?: string
          studio_id: string
        }
        Update: {
          finished_at?: string | null
          id?: string
          kind?: string
          note?: string | null
          requested_by?: string | null
          run_date?: string
          started_at?: string
          status?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_read_runs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_read_runs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_rounds: {
        Row: {
          campaign_id: string
          cap: number | null
          closed_at: string | null
          closed_by: string | null
          month: string
          studio_id: string
        }
        Insert: {
          campaign_id: string
          cap?: number | null
          closed_at?: string | null
          closed_by?: string | null
          month: string
          studio_id: string
        }
        Update: {
          campaign_id?: string
          cap?: number | null
          closed_at?: string | null
          closed_by?: string | null
          month?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_rounds_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_rounds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_rounds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_scores: {
        Row: {
          applicant_id: string
          campaign_id: string
          id: string
          note: string | null
          round: string
          score: number
          scored_at: string
          scored_by: string | null
          studio_id: string
        }
        Insert: {
          applicant_id: string
          campaign_id: string
          id?: string
          note?: string | null
          round: string
          score: number
          scored_at?: string
          scored_by?: string | null
          studio_id: string
        }
        Update: {
          applicant_id?: string
          campaign_id?: string
          id?: string
          note?: string | null
          round?: string
          score?: number
          scored_at?: string
          scored_by?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_scores_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_scores_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_scores_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_scores_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_uploads: {
        Row: {
          bytes: number
          deliverable_id: string
          id: string
          kind: string
          storage_path: string
          studio_id: string
          uploaded_at: string
        }
        Insert: {
          bytes: number
          deliverable_id: string
          id?: string
          kind: string
          storage_path: string
          studio_id: string
          uploaded_at?: string
        }
        Update: {
          bytes?: number
          deliverable_id?: string
          id?: string
          kind?: string
          storage_path?: string
          studio_id?: string
          uploaded_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_uploads_deliverable_id_fkey"
            columns: ["deliverable_id"]
            isOneToOne: false
            referencedRelation: "creator_deliverables"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_uploads_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_uploads_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      creator_visit_reels: {
        Row: {
          applicant_id: string
          booking_id: string
          campaign_id: string
          class_day: string
          class_name: string | null
          created_at: string
          due_on: string
          id: string
          membership_id: string
          reel_url: string | null
          studio_id: string
          submitted_at: string | null
          updated_at: string
        }
        Insert: {
          applicant_id: string
          booking_id: string
          campaign_id: string
          class_day: string
          class_name?: string | null
          created_at?: string
          due_on: string
          id?: string
          membership_id: string
          reel_url?: string | null
          studio_id: string
          submitted_at?: string | null
          updated_at?: string
        }
        Update: {
          applicant_id?: string
          booking_id?: string
          campaign_id?: string
          class_day?: string
          class_name?: string | null
          created_at?: string
          due_on?: string
          id?: string
          membership_id?: string
          reel_url?: string | null
          studio_id?: string
          submitted_at?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "creator_visit_reels_applicant_id_fkey"
            columns: ["applicant_id"]
            isOneToOne: false
            referencedRelation: "creator_applicants"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_visit_reels_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: true
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_visit_reels_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "creator_campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_visit_reels_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_visit_reels_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "creator_visit_reels_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      credit_ledger: {
        Row: {
          actor_user_id: string | null
          balance_after: number
          booking_id: string | null
          created_at: string
          delta: number
          expires_at: string | null
          id: string
          is_demo: boolean
          member_id: string
          membership_id: string | null
          reason: Database["public"]["Enums"]["credit_reason"]
          studio_id: string
        }
        Insert: {
          actor_user_id?: string | null
          balance_after: number
          booking_id?: string | null
          created_at?: string
          delta: number
          expires_at?: string | null
          id?: string
          is_demo?: boolean
          member_id: string
          membership_id?: string | null
          reason: Database["public"]["Enums"]["credit_reason"]
          studio_id: string
        }
        Update: {
          actor_user_id?: string | null
          balance_after?: number
          booking_id?: string | null
          created_at?: string
          delta?: number
          expires_at?: string | null
          id?: string
          is_demo?: boolean
          member_id?: string
          membership_id?: string | null
          reason?: Database["public"]["Enums"]["credit_reason"]
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "credit_ledger_actor_user_id_fkey"
            columns: ["actor_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "credit_ledger_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      dashboard_ai_config: {
        Row: {
          key: string
          note: string | null
          value: string
        }
        Insert: {
          key: string
          note?: string | null
          value: string
        }
        Update: {
          key?: string
          note?: string | null
          value?: string
        }
        Relationships: []
      }
      dashboard_narratives: {
        Row: {
          body: string | null
          completed_at: string | null
          created_at: string
          error: string | null
          facts: Json
          fallback: string
          for_date: string
          id: string
          kind: string
          lead_insight_id: string | null
          model: string | null
          net_request_id: number | null
          prompt_version: string | null
          queued_at: string
          request_body: Json | null
          response_body: Json | null
          status: string
          studio_id: string
          subject_id: string | null
        }
        Insert: {
          body?: string | null
          completed_at?: string | null
          created_at?: string
          error?: string | null
          facts?: Json
          fallback: string
          for_date: string
          id?: string
          kind: string
          lead_insight_id?: string | null
          model?: string | null
          net_request_id?: number | null
          prompt_version?: string | null
          queued_at?: string
          request_body?: Json | null
          response_body?: Json | null
          status?: string
          studio_id: string
          subject_id?: string | null
        }
        Update: {
          body?: string | null
          completed_at?: string | null
          created_at?: string
          error?: string | null
          facts?: Json
          fallback?: string
          for_date?: string
          id?: string
          kind?: string
          lead_insight_id?: string | null
          model?: string | null
          net_request_id?: number | null
          prompt_version?: string | null
          queued_at?: string
          request_body?: Json | null
          response_body?: Json | null
          status?: string
          studio_id?: string
          subject_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "dashboard_narratives_lead_insight_id_fkey"
            columns: ["lead_insight_id"]
            isOneToOne: false
            referencedRelation: "ai_insights"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "dashboard_narratives_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "dashboard_narratives_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      demand_recommendations: {
        Row: {
          created_at: string
          dow: number
          evidence: Json
          hr: number
          instructor_id: string | null
          next_occurrence_id: string | null
          next_starts_at: string | null
          rule: string
          series_id: string | null
          studio_id: string
          type_key: string
          type_name: string
          week: string
        }
        Insert: {
          created_at?: string
          dow: number
          evidence: Json
          hr: number
          instructor_id?: string | null
          next_occurrence_id?: string | null
          next_starts_at?: string | null
          rule: string
          series_id?: string | null
          studio_id: string
          type_key: string
          type_name: string
          week: string
        }
        Update: {
          created_at?: string
          dow?: number
          evidence?: Json
          hr?: number
          instructor_id?: string | null
          next_occurrence_id?: string | null
          next_starts_at?: string | null
          rule?: string
          series_id?: string | null
          studio_id?: string
          type_key?: string
          type_name?: string
          week?: string
        }
        Relationships: [
          {
            foreignKeyName: "demand_recommendations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "demand_recommendations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      demand_runs: {
        Row: {
          ms: number | null
          ran_at: string
          recommendations: number | null
          slot_weeks: number | null
          studio_id: string
          week: string
        }
        Insert: {
          ms?: number | null
          ran_at?: string
          recommendations?: number | null
          slot_weeks?: number | null
          studio_id: string
          week: string
        }
        Update: {
          ms?: number | null
          ran_at?: string
          recommendations?: number | null
          slot_weeks?: number | null
          studio_id?: string
          week?: string
        }
        Relationships: [
          {
            foreignKeyName: "demand_runs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "demand_runs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      demand_signals: {
        Row: {
          created_at: string
          id: number
          kind: string
          member_id: string
          occurrence_id: string
          reason: string | null
          studio_id: string
        }
        Insert: {
          created_at?: string
          id?: never
          kind: string
          member_id: string
          occurrence_id: string
          reason?: string | null
          studio_id: string
        }
        Update: {
          created_at?: string
          id?: never
          kind?: string
          member_id?: string
          occurrence_id?: string
          reason?: string | null
          studio_id?: string
        }
        Relationships: []
      }
      demand_slot_weeks: {
        Row: {
          booked: number
          booked_members: string[]
          capacity: number
          coaches: string[]
          computed_at: string
          dow: number
          flex_lost_1: number
          holding_cents: number
          holding_empty: number
          hr: number
          instructor_id: string | null
          is_launch: boolean
          n_classes: number
          ran: number
          series_id: string | null
          studio_id: string
          tier: string
          type_key: string
          type_name: string
          wanted_checkout: string[]
          wanted_open: string[]
          wanted_refused: string[]
          wanted_waitlist: string[]
          week: string
        }
        Insert: {
          booked: number
          booked_members?: string[]
          capacity: number
          coaches?: string[]
          computed_at?: string
          dow: number
          flex_lost_1?: number
          holding_cents?: number
          holding_empty?: number
          hr: number
          instructor_id?: string | null
          is_launch?: boolean
          n_classes: number
          ran: number
          series_id?: string | null
          studio_id: string
          tier: string
          type_key: string
          type_name: string
          wanted_checkout?: string[]
          wanted_open?: string[]
          wanted_refused?: string[]
          wanted_waitlist?: string[]
          week: string
        }
        Update: {
          booked?: number
          booked_members?: string[]
          capacity?: number
          coaches?: string[]
          computed_at?: string
          dow?: number
          flex_lost_1?: number
          holding_cents?: number
          holding_empty?: number
          hr?: number
          instructor_id?: string | null
          is_launch?: boolean
          n_classes?: number
          ran?: number
          series_id?: string | null
          studio_id?: string
          tier?: string
          type_key?: string
          type_name?: string
          wanted_checkout?: string[]
          wanted_open?: string[]
          wanted_refused?: string[]
          wanted_waitlist?: string[]
          week?: string
        }
        Relationships: [
          {
            foreignKeyName: "demand_slot_weeks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "demand_slot_weeks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      device_tokens: {
        Row: {
          app_version: string | null
          created_at: string
          id: string
          last_seen_at: string
          platform: string
          revoked_at: string | null
          studio_id: string
          token: string
          user_id: string
        }
        Insert: {
          app_version?: string | null
          created_at?: string
          id?: string
          last_seen_at?: string
          platform: string
          revoked_at?: string | null
          studio_id: string
          token: string
          user_id: string
        }
        Update: {
          app_version?: string | null
          created_at?: string
          id?: string
          last_seen_at?: string
          platform?: string
          revoked_at?: string | null
          studio_id?: string
          token?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "device_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "device_tokens_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      discount_code_batches: {
        Row: {
          amount_off_cents: number | null
          cancelled_at: string | null
          created_at: string
          created_by: string | null
          ends_on: string
          id: string
          image_url: string | null
          kind: string
          max_uses: number | null
          name: string
          pct: number | null
          plan_ids: string[]
          private_sessions: boolean
          product_ids: string[]
          starts_on: string
          studio_id: string
        }
        Insert: {
          amount_off_cents?: number | null
          cancelled_at?: string | null
          created_at?: string
          created_by?: string | null
          ends_on: string
          id?: string
          image_url?: string | null
          kind: string
          max_uses?: number | null
          name: string
          pct?: number | null
          plan_ids?: string[]
          private_sessions?: boolean
          product_ids?: string[]
          starts_on: string
          studio_id: string
        }
        Update: {
          amount_off_cents?: number | null
          cancelled_at?: string | null
          created_at?: string
          created_by?: string | null
          ends_on?: string
          id?: string
          image_url?: string | null
          kind?: string
          max_uses?: number | null
          name?: string
          pct?: number | null
          plan_ids?: string[]
          private_sessions?: boolean
          product_ids?: string[]
          starts_on?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "discount_code_batches_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_batches_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_batches_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      discount_code_checks: {
        Row: {
          buyer_email: string | null
          created_at: string
          id: number
          member_id: string | null
          ok: boolean
          studio_id: string
        }
        Insert: {
          buyer_email?: string | null
          created_at?: string
          id?: number
          member_id?: string | null
          ok: boolean
          studio_id: string
        }
        Update: {
          buyer_email?: string | null
          created_at?: string
          id?: number
          member_id?: string | null
          ok?: boolean
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "discount_code_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      discount_code_uses: {
        Row: {
          amount_off_cents: number
          batch_id: string
          buyer_email: string | null
          code_id: string
          created_at: string
          id: string
          list_cents: number | null
          member_id: string | null
          payment_id: string | null
          plan_id: string | null
          private_occurrence_id: string | null
          product_order_id: string | null
          purchase_id: string | null
          redeemed_at: string | null
          released_at: string | null
          returned_at: string | null
          status: string
          studio_id: string
        }
        Insert: {
          amount_off_cents?: number
          batch_id: string
          buyer_email?: string | null
          code_id: string
          created_at?: string
          id?: string
          list_cents?: number | null
          member_id?: string | null
          payment_id?: string | null
          plan_id?: string | null
          private_occurrence_id?: string | null
          product_order_id?: string | null
          purchase_id?: string | null
          redeemed_at?: string | null
          released_at?: string | null
          returned_at?: string | null
          status: string
          studio_id: string
        }
        Update: {
          amount_off_cents?: number
          batch_id?: string
          buyer_email?: string | null
          code_id?: string
          created_at?: string
          id?: string
          list_cents?: number | null
          member_id?: string | null
          payment_id?: string | null
          plan_id?: string | null
          private_occurrence_id?: string | null
          product_order_id?: string | null
          purchase_id?: string | null
          redeemed_at?: string | null
          released_at?: string | null
          returned_at?: string | null
          status?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "discount_code_uses_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "discount_code_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_code_id_fkey"
            columns: ["code_id"]
            isOneToOne: false
            referencedRelation: "discount_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_private_occurrence_id_fkey"
            columns: ["private_occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_product_order_id_fkey"
            columns: ["product_order_id"]
            isOneToOne: false
            referencedRelation: "product_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_purchase_id_fkey"
            columns: ["purchase_id"]
            isOneToOne: false
            referencedRelation: "xendit_purchases"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_code_uses_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      discount_codes: {
        Row: {
          batch_id: string
          cancelled_at: string | null
          cancelled_by: string | null
          code: string
          created_at: string
          id: string
          member_id: string | null
          studio_id: string
          valid_until: string | null
        }
        Insert: {
          batch_id: string
          cancelled_at?: string | null
          cancelled_by?: string | null
          code: string
          created_at?: string
          id?: string
          member_id?: string | null
          studio_id: string
          valid_until?: string | null
        }
        Update: {
          batch_id?: string
          cancelled_at?: string | null
          cancelled_by?: string | null
          code?: string
          created_at?: string
          id?: string
          member_id?: string | null
          studio_id?: string
          valid_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "discount_codes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "discount_code_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_codes_cancelled_by_fkey"
            columns: ["cancelled_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_codes_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_codes_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_codes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "discount_codes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      first_class_offers: {
        Row: {
          amount_off_cents: number | null
          batch_id: string
          booking_id: string | null
          code_id: string
          created_at: string
          expires_at: string
          id: string
          kind: string
          member_id: string
          notification_id: string | null
          occurrence_id: string | null
          offer_line: string
          pct: number | null
          plan_ids: string[]
          reminded_at: string | null
          sent_at: string
          studio_id: string
          used_at: string | null
        }
        Insert: {
          amount_off_cents?: number | null
          batch_id: string
          booking_id?: string | null
          code_id: string
          created_at?: string
          expires_at: string
          id?: string
          kind: string
          member_id: string
          notification_id?: string | null
          occurrence_id?: string | null
          offer_line: string
          pct?: number | null
          plan_ids?: string[]
          reminded_at?: string | null
          sent_at: string
          studio_id: string
          used_at?: string | null
        }
        Update: {
          amount_off_cents?: number | null
          batch_id?: string
          booking_id?: string | null
          code_id?: string
          created_at?: string
          expires_at?: string
          id?: string
          kind?: string
          member_id?: string
          notification_id?: string | null
          occurrence_id?: string | null
          offer_line?: string
          pct?: number | null
          plan_ids?: string[]
          reminded_at?: string | null
          sent_at?: string
          studio_id?: string
          used_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "first_class_offers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "discount_code_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_code_id_fkey"
            columns: ["code_id"]
            isOneToOne: false
            referencedRelation: "discount_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "first_class_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      flex_nudges: {
        Row: {
          booking_id: string
          created_at: string
          id: string
          member_id: string
          moved_at: string | null
          moved_from_name: string | null
          moved_from_occurrence_id: string | null
          moved_to_occurrence_id: string | null
          n_more: number | null
          occurrence_id: string
          opened_at: string | null
          opened_via: string | null
          option_count: number | null
          sent_at: string | null
          studio_id: string
        }
        Insert: {
          booking_id: string
          created_at?: string
          id?: string
          member_id: string
          moved_at?: string | null
          moved_from_name?: string | null
          moved_from_occurrence_id?: string | null
          moved_to_occurrence_id?: string | null
          n_more?: number | null
          occurrence_id: string
          opened_at?: string | null
          opened_via?: string | null
          option_count?: number | null
          sent_at?: string | null
          studio_id: string
        }
        Update: {
          booking_id?: string
          created_at?: string
          id?: string
          member_id?: string
          moved_at?: string | null
          moved_from_name?: string | null
          moved_from_occurrence_id?: string | null
          moved_to_occurrence_id?: string | null
          n_more?: number | null
          occurrence_id?: string
          opened_at?: string | null
          opened_via?: string | null
          option_count?: number | null
          sent_at?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "flex_nudges_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: true
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_moved_from_occurrence_id_fkey"
            columns: ["moved_from_occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_moved_to_occurrence_id_fkey"
            columns: ["moved_to_occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "flex_nudges_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      friend_invites: {
        Row: {
          booking_id: string
          created_at: string
          held_at: string | null
          id: string
          membership_id: string
          period_start: string | null
          returned_at: string | null
          state: string
          studio_id: string
          used_at: string | null
        }
        Insert: {
          booking_id: string
          created_at?: string
          held_at?: string | null
          id?: string
          membership_id: string
          period_start?: string | null
          returned_at?: string | null
          state: string
          studio_id: string
          used_at?: string | null
        }
        Update: {
          booking_id?: string
          created_at?: string
          held_at?: string | null
          id?: string
          membership_id?: string
          period_start?: string | null
          returned_at?: string | null
          state?: string
          studio_id?: string
          used_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "friend_invites_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: true
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "friend_invites_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "friend_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "friend_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      gift_card_transactions: {
        Row: {
          balance_after: number
          created_at: string
          delta_cents: number
          gift_card_id: string
          id: string
          payment_id: string | null
          studio_id: string
        }
        Insert: {
          balance_after: number
          created_at?: string
          delta_cents: number
          gift_card_id: string
          id?: string
          payment_id?: string | null
          studio_id: string
        }
        Update: {
          balance_after?: number
          created_at?: string
          delta_cents?: number
          gift_card_id?: string
          id?: string
          payment_id?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "gift_card_transactions_gift_card_id_fkey"
            columns: ["gift_card_id"]
            isOneToOne: false
            referencedRelation: "gift_cards"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_card_transactions_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_card_transactions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_card_transactions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      gift_cards: {
        Row: {
          amount_cents: number | null
          balance_cents: number | null
          buyer_email: string | null
          buyer_member_id: string | null
          buyer_name: string | null
          card_image_path: string | null
          code: string | null
          code_hash: string | null
          code_last4: string | null
          created_at: string
          credit_id: string | null
          currency: string | null
          delivery_date: string | null
          expires_on: string | null
          id: string
          initial_amount_cents: number | null
          issued_at: string | null
          message: string | null
          purchaser_member_id: string | null
          recipient_email: string | null
          recipient_name: string | null
          redeemed_at: string | null
          redeemed_by_member_id: string | null
          status: string
          studio_id: string
          updated_at: string
          void_reason: string | null
          voided_at: string | null
          voided_by: string | null
        }
        Insert: {
          amount_cents?: number | null
          balance_cents?: number | null
          buyer_email?: string | null
          buyer_member_id?: string | null
          buyer_name?: string | null
          card_image_path?: string | null
          code?: string | null
          code_hash?: string | null
          code_last4?: string | null
          created_at?: string
          credit_id?: string | null
          currency?: string | null
          delivery_date?: string | null
          expires_on?: string | null
          id?: string
          initial_amount_cents?: number | null
          issued_at?: string | null
          message?: string | null
          purchaser_member_id?: string | null
          recipient_email?: string | null
          recipient_name?: string | null
          redeemed_at?: string | null
          redeemed_by_member_id?: string | null
          status?: string
          studio_id: string
          updated_at?: string
          void_reason?: string | null
          voided_at?: string | null
          voided_by?: string | null
        }
        Update: {
          amount_cents?: number | null
          balance_cents?: number | null
          buyer_email?: string | null
          buyer_member_id?: string | null
          buyer_name?: string | null
          card_image_path?: string | null
          code?: string | null
          code_hash?: string | null
          code_last4?: string | null
          created_at?: string
          credit_id?: string | null
          currency?: string | null
          delivery_date?: string | null
          expires_on?: string | null
          id?: string
          initial_amount_cents?: number | null
          issued_at?: string | null
          message?: string | null
          purchaser_member_id?: string | null
          recipient_email?: string | null
          recipient_name?: string | null
          redeemed_at?: string | null
          redeemed_by_member_id?: string | null
          status?: string
          studio_id?: string
          updated_at?: string
          void_reason?: string | null
          voided_at?: string | null
          voided_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "gift_cards_buyer_member_id_fkey"
            columns: ["buyer_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_buyer_member_id_fkey"
            columns: ["buyer_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_credit_id_fkey"
            columns: ["credit_id"]
            isOneToOne: false
            referencedRelation: "member_credits"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_purchaser_member_id_fkey"
            columns: ["purchaser_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_purchaser_member_id_fkey"
            columns: ["purchaser_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_redeemed_by_member_id_fkey"
            columns: ["redeemed_by_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_redeemed_by_member_id_fkey"
            columns: ["redeemed_by_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gift_cards_voided_by_fkey"
            columns: ["voided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      group_bookings: {
        Row: {
          booking_id: string
          created_at: string
          group_purchase_id: string
          id: string
          is_host: boolean
          member_id: string
          studio_id: string
        }
        Insert: {
          booking_id: string
          created_at?: string
          group_purchase_id: string
          id?: string
          is_host?: boolean
          member_id: string
          studio_id: string
        }
        Update: {
          booking_id?: string
          created_at?: string
          group_purchase_id?: string
          id?: string
          is_host?: boolean
          member_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "group_bookings_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_bookings_group_purchase_id_fkey"
            columns: ["group_purchase_id"]
            isOneToOne: false
            referencedRelation: "group_purchases"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_bookings_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_bookings_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_bookings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_bookings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      group_purchases: {
        Row: {
          booked_at: string | null
          created_at: string
          expires_on: string
          group_size: number
          host_member_id: string
          id: string
          occurrence_id: string | null
          plan_id: string
          status: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          booked_at?: string | null
          created_at?: string
          expires_on: string
          group_size: number
          host_member_id: string
          id?: string
          occurrence_id?: string | null
          plan_id: string
          status?: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          booked_at?: string | null
          created_at?: string
          expires_on?: string
          group_size?: number
          host_member_id?: string
          id?: string
          occurrence_id?: string | null
          plan_id?: string
          status?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "group_purchases_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_purchases_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_purchases_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_purchases_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_purchases_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "group_purchases_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      growth_dismissals: {
        Row: {
          created_at: string
          dismissed_by: string | null
          dow: number
          expires_on: string
          id: string
          series_id: string
          studio_id: string
        }
        Insert: {
          created_at?: string
          dismissed_by?: string | null
          dow: number
          expires_on: string
          id?: string
          series_id: string
          studio_id: string
        }
        Update: {
          created_at?: string
          dismissed_by?: string | null
          dow?: number
          expires_on?: string
          id?: string
          series_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "growth_dismissals_series_id_fkey"
            columns: ["series_id"]
            isOneToOne: false
            referencedRelation: "class_series"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "growth_dismissals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "growth_dismissals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      guest_passes: {
        Row: {
          created_at: string
          guest_booking_id: string | null
          guest_email: string
          guest_member_id: string
          host_booking_id: string | null
          host_member_id: string | null
          host_name_at_invite: string | null
          id: string
          invited_at: string | null
          occurrence_id: string
          status: string
          studio_id: string
          waiver_signed_at: string | null
        }
        Insert: {
          created_at?: string
          guest_booking_id?: string | null
          guest_email: string
          guest_member_id: string
          host_booking_id?: string | null
          host_member_id?: string | null
          host_name_at_invite?: string | null
          id?: string
          invited_at?: string | null
          occurrence_id: string
          status?: string
          studio_id: string
          waiver_signed_at?: string | null
        }
        Update: {
          created_at?: string
          guest_booking_id?: string | null
          guest_email?: string
          guest_member_id?: string
          host_booking_id?: string | null
          host_member_id?: string | null
          host_name_at_invite?: string | null
          id?: string
          invited_at?: string | null
          occurrence_id?: string
          status?: string
          studio_id?: string
          waiver_signed_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "guest_passes_guest_booking_id_fkey"
            columns: ["guest_booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_guest_member_id_fkey"
            columns: ["guest_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_guest_member_id_fkey"
            columns: ["guest_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_host_booking_id_fkey"
            columns: ["host_booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_host_member_id_fkey"
            columns: ["host_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "guest_passes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      import_rows: {
        Row: {
          created_at: string
          entity_id: string | null
          entity_table: string | null
          error: string | null
          id: string
          import_id: string
          normalized: Json | null
          raw: Json
          row_number: number
          status: string
        }
        Insert: {
          created_at?: string
          entity_id?: string | null
          entity_table?: string | null
          error?: string | null
          id?: string
          import_id: string
          normalized?: Json | null
          raw: Json
          row_number: number
          status?: string
        }
        Update: {
          created_at?: string
          entity_id?: string | null
          entity_table?: string | null
          error?: string | null
          id?: string
          import_id?: string
          normalized?: Json | null
          raw?: Json
          row_number?: number
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_rows_import_id_fkey"
            columns: ["import_id"]
            isOneToOne: false
            referencedRelation: "imports"
            referencedColumns: ["id"]
          },
        ]
      }
      imports: {
        Row: {
          created_at: string
          created_by: string | null
          error_count: number
          filename: string
          id: string
          mapping: Json
          report: Json
          row_count: number
          status: Database["public"]["Enums"]["import_status"]
          studio_id: string
          type: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          error_count?: number
          filename: string
          id?: string
          mapping?: Json
          report?: Json
          row_count?: number
          status?: Database["public"]["Enums"]["import_status"]
          studio_id: string
          type: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          error_count?: number
          filename?: string
          id?: string
          mapping?: Json
          report?: Json
          row_count?: number
          status?: Database["public"]["Enums"]["import_status"]
          studio_id?: string
          type?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "imports_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "imports_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "imports_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      insight_config: {
        Row: {
          key: string
          note: string | null
          studio_id: string | null
          updated_at: string
          value: number
        }
        Insert: {
          key: string
          note?: string | null
          studio_id?: string | null
          updated_at?: string
          value: number
        }
        Update: {
          key?: string
          note?: string | null
          studio_id?: string | null
          updated_at?: string
          value?: number
        }
        Relationships: [
          {
            foreignKeyName: "insight_config_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "insight_config_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_achievements: {
        Row: {
          acknowledged_at: string | null
          created_at: string
          definition_id: string
          earned_at: string
          id: string
          instructor_id: string
          studio_id: string
        }
        Insert: {
          acknowledged_at?: string | null
          created_at?: string
          definition_id: string
          earned_at?: string
          id?: string
          instructor_id: string
          studio_id: string
        }
        Update: {
          acknowledged_at?: string | null
          created_at?: string
          definition_id?: string
          earned_at?: string
          id?: string
          instructor_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_achievements_definition_id_fkey"
            columns: ["definition_id"]
            isOneToOne: false
            referencedRelation: "achievement_definitions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_achievements_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_achievements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_achievements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_availability: {
        Row: {
          approval_status: string
          created_at: string
          created_by: string | null
          day_of_week: number | null
          effective_from: string | null
          effective_to: string | null
          ends_at_time: string | null
          exception_date: string | null
          id: string
          instructor_id: string
          is_available: boolean
          note: string | null
          starts_at_time: string | null
          studio_id: string
          submission_id: string | null
          updated_at: string
        }
        Insert: {
          approval_status?: string
          created_at?: string
          created_by?: string | null
          day_of_week?: number | null
          effective_from?: string | null
          effective_to?: string | null
          ends_at_time?: string | null
          exception_date?: string | null
          id?: string
          instructor_id: string
          is_available?: boolean
          note?: string | null
          starts_at_time?: string | null
          studio_id: string
          submission_id?: string | null
          updated_at?: string
        }
        Update: {
          approval_status?: string
          created_at?: string
          created_by?: string | null
          day_of_week?: number | null
          effective_from?: string | null
          effective_to?: string | null
          ends_at_time?: string | null
          exception_date?: string | null
          id?: string
          instructor_id?: string
          is_available?: boolean
          note?: string | null
          starts_at_time?: string | null
          studio_id?: string
          submission_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_availability_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_availability_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_availability_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_availability_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_availability_submission_id_fkey"
            columns: ["submission_id"]
            isOneToOne: false
            referencedRelation: "availability_submissions"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_class_types: {
        Row: {
          class_type_id: string
          created_at: string
          created_by: string | null
          instructor_id: string
          studio_id: string
        }
        Insert: {
          class_type_id: string
          created_at?: string
          created_by?: string | null
          instructor_id: string
          studio_id: string
        }
        Update: {
          class_type_id?: string
          created_at?: string
          created_by?: string | null
          instructor_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_class_types_class_type_id_fkey"
            columns: ["class_type_id"]
            isOneToOne: false
            referencedRelation: "class_types"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_class_types_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_class_types_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_class_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_class_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_commitments: {
        Row: {
          created_at: string
          created_by: string | null
          ends_on: string | null
          id: string
          instructor_id: string
          min_per_week: number
          note: string | null
          shift_preference: string
          starts_on: string
          status: string
          studio_id: string
          target_per_week: number
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          ends_on?: string | null
          id?: string
          instructor_id: string
          min_per_week?: number
          note?: string | null
          shift_preference?: string
          starts_on: string
          status?: string
          studio_id: string
          target_per_week?: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          ends_on?: string | null
          id?: string
          instructor_id?: string
          min_per_week?: number
          note?: string | null
          shift_preference?: string
          starts_on?: string
          status?: string
          studio_id?: string
          target_per_week?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_commitments_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_commitments_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_commitments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_commitments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_pay_records: {
        Row: {
          amount_cents: number
          basis: Json | null
          confirm_method: string | null
          confirm_note: string | null
          confirmed_at: string | null
          confirmed_by: string | null
          created_at: string
          created_by: string | null
          currency: string
          id: string
          instructor_id: string
          is_demo: boolean
          note: string | null
          occurrence_id: string | null
          period_id: string
          rate_version_id: string | null
          source_id: string | null
          studio_id: string
          type: Database["public"]["Enums"]["pay_record_type"]
        }
        Insert: {
          amount_cents: number
          basis?: Json | null
          confirm_method?: string | null
          confirm_note?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by?: string | null
          currency: string
          id?: string
          instructor_id: string
          is_demo?: boolean
          note?: string | null
          occurrence_id?: string | null
          period_id: string
          rate_version_id?: string | null
          source_id?: string | null
          studio_id: string
          type: Database["public"]["Enums"]["pay_record_type"]
        }
        Update: {
          amount_cents?: number
          basis?: Json | null
          confirm_method?: string | null
          confirm_note?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          id?: string
          instructor_id?: string
          is_demo?: boolean
          note?: string | null
          occurrence_id?: string | null
          period_id?: string
          rate_version_id?: string | null
          source_id?: string | null
          studio_id?: string
          type?: Database["public"]["Enums"]["pay_record_type"]
        }
        Relationships: [
          {
            foreignKeyName: "instructor_pay_records_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_records_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_records_period_id_fkey"
            columns: ["period_id"]
            isOneToOne: false
            referencedRelation: "pay_periods"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_records_rate_version_id_fkey"
            columns: ["rate_version_id"]
            isOneToOne: false
            referencedRelation: "instructor_rate_versions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_records_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_records_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_pay_settlements: {
        Row: {
          created_at: string
          id: string
          instructor_id: string
          method: string
          paid_on: string
          period_id: string
          proof_path: string | null
          recorded_by: string | null
          reference: string | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          instructor_id: string
          method: string
          paid_on: string
          period_id: string
          proof_path?: string | null
          recorded_by?: string | null
          reference?: string | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          instructor_id?: string
          method?: string
          paid_on?: string
          period_id?: string
          proof_path?: string | null
          recorded_by?: string | null
          reference?: string | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "instructor_pay_settlements_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_settlements_period_id_fkey"
            columns: ["period_id"]
            isOneToOne: false
            referencedRelation: "pay_periods"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_settlements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_pay_settlements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructor_rate_versions: {
        Row: {
          base_rate_cents: number
          created_at: string
          created_by: string | null
          currency: string
          duo_rate_cents: number | null
          effective_from: string
          full_house_bonus_cents: number
          full_house_total_cents: number | null
          id: string
          instructor_id: string
          is_demo: boolean
          note: string | null
          pay_model: Database["public"]["Enums"]["pay_model"]
          pay_tier: string | null
          per_head_rate_cents: number
          per_head_threshold: number
          private_rate_cents: number | null
          studio_id: string
          trio_rate_cents: number | null
        }
        Insert: {
          base_rate_cents?: number
          created_at?: string
          created_by?: string | null
          currency: string
          duo_rate_cents?: number | null
          effective_from: string
          full_house_bonus_cents?: number
          full_house_total_cents?: number | null
          id?: string
          instructor_id: string
          is_demo?: boolean
          note?: string | null
          pay_model?: Database["public"]["Enums"]["pay_model"]
          pay_tier?: string | null
          per_head_rate_cents?: number
          per_head_threshold?: number
          private_rate_cents?: number | null
          studio_id: string
          trio_rate_cents?: number | null
        }
        Update: {
          base_rate_cents?: number
          created_at?: string
          created_by?: string | null
          currency?: string
          duo_rate_cents?: number | null
          effective_from?: string
          full_house_bonus_cents?: number
          full_house_total_cents?: number | null
          id?: string
          instructor_id?: string
          is_demo?: boolean
          note?: string | null
          pay_model?: Database["public"]["Enums"]["pay_model"]
          pay_tier?: string | null
          per_head_rate_cents?: number
          per_head_threshold?: number
          private_rate_cents?: number | null
          studio_id?: string
          trio_rate_cents?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "instructor_rate_versions_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_rate_versions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructor_rate_versions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      instructors: {
        Row: {
          avatar_url: string | null
          bio: string | null
          certifications: Json
          color: string | null
          core_classes_per_week: number | null
          core_weekly_cap: number | null
          created_at: string
          display_name: string
          guide_seen_at: string | null
          hints_seen: Json
          id: string
          is_demo: boolean
          staff_id: string | null
          status: string
          studio_id: string
          teaches_privates: boolean
          updated_at: string
          wrapped_poster_url: string | null
          wrapped_style: string | null
        }
        Insert: {
          avatar_url?: string | null
          bio?: string | null
          certifications?: Json
          color?: string | null
          core_classes_per_week?: number | null
          core_weekly_cap?: number | null
          created_at?: string
          display_name: string
          guide_seen_at?: string | null
          hints_seen?: Json
          id?: string
          is_demo?: boolean
          staff_id?: string | null
          status?: string
          studio_id: string
          teaches_privates?: boolean
          updated_at?: string
          wrapped_poster_url?: string | null
          wrapped_style?: string | null
        }
        Update: {
          avatar_url?: string | null
          bio?: string | null
          certifications?: Json
          color?: string | null
          core_classes_per_week?: number | null
          core_weekly_cap?: number | null
          created_at?: string
          display_name?: string
          guide_seen_at?: string | null
          hints_seen?: Json
          id?: string
          is_demo?: boolean
          staff_id?: string | null
          status?: string
          studio_id?: string
          teaches_privates?: boolean
          updated_at?: string
          wrapped_poster_url?: string | null
          wrapped_style?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "instructors_staff_id_fkey"
            columns: ["staff_id"]
            isOneToOne: false
            referencedRelation: "studio_staff"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructors_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "instructors_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      job_runs: {
        Row: {
          attempts: number
          error: string | null
          finished_at: string | null
          id: string
          job_key: string
          run_for: string
          started_at: string
          status: string
        }
        Insert: {
          attempts?: number
          error?: string | null
          finished_at?: string | null
          id?: string
          job_key: string
          run_for: string
          started_at?: string
          status?: string
        }
        Update: {
          attempts?: number
          error?: string | null
          finished_at?: string | null
          id?: string
          job_key?: string
          run_for?: string
          started_at?: string
          status?: string
        }
        Relationships: []
      }
      locations: {
        Row: {
          address: Json | null
          created_at: string
          id: string
          is_primary: boolean
          latitude: number | null
          longitude: number | null
          name: string
          self_checkin_accuracy_cap_m: number
          self_checkin_radius_m: number
          self_checkin_requires_location: boolean
          status: string
          studio_id: string
          timezone: string | null
          updated_at: string
        }
        Insert: {
          address?: Json | null
          created_at?: string
          id?: string
          is_primary?: boolean
          latitude?: number | null
          longitude?: number | null
          name: string
          self_checkin_accuracy_cap_m?: number
          self_checkin_radius_m?: number
          self_checkin_requires_location?: boolean
          status?: string
          studio_id: string
          timezone?: string | null
          updated_at?: string
        }
        Update: {
          address?: Json | null
          created_at?: string
          id?: string
          is_primary?: boolean
          latitude?: number | null
          longitude?: number | null
          name?: string
          self_checkin_accuracy_cap_m?: number
          self_checkin_radius_m?: number
          self_checkin_requires_location?: boolean
          status?: string
          studio_id?: string
          timezone?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "locations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "locations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_achievements: {
        Row: {
          acknowledged_at: string | null
          created_at: string
          definition_id: string
          earned_at: string
          id: string
          member_id: string
          studio_id: string
        }
        Insert: {
          acknowledged_at?: string | null
          created_at?: string
          definition_id: string
          earned_at?: string
          id?: string
          member_id: string
          studio_id: string
        }
        Update: {
          acknowledged_at?: string | null
          created_at?: string
          definition_id?: string
          earned_at?: string
          id?: string
          member_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_achievements_definition_id_fkey"
            columns: ["definition_id"]
            isOneToOne: false
            referencedRelation: "achievement_definitions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_achievements_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_achievements_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_achievements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_achievements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_contacts: {
        Row: {
          contacted_at: string
          id: string
          member_id: string
          method: string
          outcome: string | null
          outcome_at: string | null
          outcome_days: number | null
          situation: string
          staff_id: string | null
          studio_id: string
          subject: string | null
        }
        Insert: {
          contacted_at?: string
          id?: string
          member_id: string
          method: string
          outcome?: string | null
          outcome_at?: string | null
          outcome_days?: number | null
          situation: string
          staff_id?: string | null
          studio_id: string
          subject?: string | null
        }
        Update: {
          contacted_at?: string
          id?: string
          member_id?: string
          method?: string
          outcome?: string | null
          outcome_at?: string | null
          outcome_days?: number | null
          situation?: string
          staff_id?: string | null
          studio_id?: string
          subject?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_contacts_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_contacts_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_contacts_staff_id_fkey"
            columns: ["staff_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_contacts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_contacts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_credits: {
        Row: {
          amount_cents: number
          booking_id: string | null
          created_at: string
          created_by: string | null
          currency: string
          id: string
          member_id: string
          note: string | null
          payment_id: string | null
          reason: string
          source_credit_id: string | null
          studio_id: string
          transfer_id: string | null
          used_cents: number
          void_reason: string | null
          voided_at: string | null
        }
        Insert: {
          amount_cents: number
          booking_id?: string | null
          created_at?: string
          created_by?: string | null
          currency: string
          id?: string
          member_id: string
          note?: string | null
          payment_id?: string | null
          reason: string
          source_credit_id?: string | null
          studio_id: string
          transfer_id?: string | null
          used_cents?: number
          void_reason?: string | null
          voided_at?: string | null
        }
        Update: {
          amount_cents?: number
          booking_id?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          id?: string
          member_id?: string
          note?: string | null
          payment_id?: string | null
          reason?: string
          source_credit_id?: string | null
          studio_id?: string
          transfer_id?: string | null
          used_cents?: number
          void_reason?: string | null
          voided_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_credits_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_source_credit_id_fkey"
            columns: ["source_credit_id"]
            isOneToOne: false
            referencedRelation: "member_credits"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_credits_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_dismissals: {
        Row: {
          dismissed_at: string
          key: string
          member_id: string
        }
        Insert: {
          dismissed_at?: string
          key: string
          member_id: string
        }
        Update: {
          dismissed_at?: string
          key?: string
          member_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_dismissals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_dismissals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
        ]
      }
      member_documents: {
        Row: {
          created_at: string
          filename: string
          id: string
          kind: string
          member_id: string
          mime_type: string | null
          note: string | null
          signed_at: string | null
          size_bytes: number | null
          storage_path: string
          studio_id: string
          updated_at: string
          uploaded_by: string | null
        }
        Insert: {
          created_at?: string
          filename: string
          id?: string
          kind?: string
          member_id: string
          mime_type?: string | null
          note?: string | null
          signed_at?: string | null
          size_bytes?: number | null
          storage_path: string
          studio_id: string
          updated_at?: string
          uploaded_by?: string | null
        }
        Update: {
          created_at?: string
          filename?: string
          id?: string
          kind?: string
          member_id?: string
          mime_type?: string | null
          note?: string | null
          signed_at?: string | null
          size_bytes?: number | null
          storage_path?: string
          studio_id?: string
          updated_at?: string
          uploaded_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_documents_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_documents_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_documents_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_documents_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_documents_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      member_goals: {
        Row: {
          completed_at: string | null
          created_at: string
          current_value: number
          id: string
          member_id: string
          status: string
          studio_id: string
          target_date: string | null
          target_type: string
          target_value: number | null
          title: string
          updated_at: string
        }
        Insert: {
          completed_at?: string | null
          created_at?: string
          current_value?: number
          id?: string
          member_id: string
          status?: string
          studio_id: string
          target_date?: string | null
          target_type: string
          target_value?: number | null
          title: string
          updated_at?: string
        }
        Update: {
          completed_at?: string | null
          created_at?: string
          current_value?: number
          id?: string
          member_id?: string
          status?: string
          studio_id?: string
          target_date?: string | null
          target_type?: string
          target_value?: number | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_goals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_goals_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_goals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_goals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_infractions: {
        Row: {
          booking_id: string
          created_at: string
          id: string
          is_demo: boolean
          kind: string
          member_id: string
          occurred_at: string
          occurrence_id: string | null
          status: string
          studio_id: string
          voided_at: string | null
          voided_by: string | null
          voided_reason: string | null
        }
        Insert: {
          booking_id: string
          created_at?: string
          id?: string
          is_demo?: boolean
          kind: string
          member_id: string
          occurred_at: string
          occurrence_id?: string | null
          status?: string
          studio_id: string
          voided_at?: string | null
          voided_by?: string | null
          voided_reason?: string | null
        }
        Update: {
          booking_id?: string
          created_at?: string
          id?: string
          is_demo?: boolean
          kind?: string
          member_id?: string
          occurred_at?: string
          occurrence_id?: string | null
          status?: string
          studio_id?: string
          voided_at?: string | null
          voided_by?: string | null
          voided_reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_infractions_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_infractions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_infractions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_infractions_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_infractions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_infractions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_invites: {
        Row: {
          accepted_at: string | null
          accepted_by: string | null
          created_at: string
          created_by: string | null
          email: string
          expires_at: string
          id: string
          member_id: string
          studio_id: string
          token_hash: string
        }
        Insert: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          created_by?: string | null
          email: string
          expires_at: string
          id?: string
          member_id: string
          studio_id: string
          token_hash: string
        }
        Update: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          created_by?: string | null
          email?: string
          expires_at?: string
          id?: string
          member_id?: string
          studio_id?: string
          token_hash?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_invites_accepted_by_fkey"
            columns: ["accepted_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_invites_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_invites_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_invites_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_notes: {
        Row: {
          active: boolean
          author_user_id: string | null
          body: string
          category: Database["public"]["Enums"]["note_category"]
          created_at: string
          id: string
          managers_only: boolean
          member_id: string
          pinned: boolean
          studio_id: string
          updated_at: string
        }
        Insert: {
          active?: boolean
          author_user_id?: string | null
          body: string
          category?: Database["public"]["Enums"]["note_category"]
          created_at?: string
          id?: string
          managers_only?: boolean
          member_id: string
          pinned?: boolean
          studio_id: string
          updated_at?: string
        }
        Update: {
          active?: boolean
          author_user_id?: string | null
          body?: string
          category?: Database["public"]["Enums"]["note_category"]
          created_at?: string
          id?: string
          managers_only?: boolean
          member_id?: string
          pinned?: boolean
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_notes_author_user_id_fkey"
            columns: ["author_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_notes_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_notes_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_notes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_notes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_payment_customers: {
        Row: {
          created_at: string
          customer_ref: string
          member_id: string
          provider: Database["public"]["Enums"]["payment_provider"]
          studio_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          customer_ref: string
          member_id: string
          provider: Database["public"]["Enums"]["payment_provider"]
          studio_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          customer_ref?: string
          member_id?: string
          provider?: Database["public"]["Enums"]["payment_provider"]
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_payment_customers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_customers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_customers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_customers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_payment_methods: {
        Row: {
          account_last4: string | null
          brand: string | null
          channel: string | null
          created_at: string
          id: string
          last4: string | null
          member_id: string
          provider: string
          removed_at: string | null
          status: string
          studio_id: string
          token_id: string
          updated_at: string
        }
        Insert: {
          account_last4?: string | null
          brand?: string | null
          channel?: string | null
          created_at?: string
          id?: string
          last4?: string | null
          member_id: string
          provider?: string
          removed_at?: string | null
          status?: string
          studio_id: string
          token_id: string
          updated_at?: string
        }
        Update: {
          account_last4?: string | null
          brand?: string | null
          channel?: string | null
          created_at?: string
          id?: string
          last4?: string | null
          member_id?: string
          provider?: string
          removed_at?: string | null
          status?: string
          studio_id?: string
          token_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_payment_methods_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_methods_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_methods_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_payment_methods_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_students: {
        Row: {
          member_id: string
          school: string | null
          studio_id: string
          updated_at: string
          verified: boolean
          verified_until: string | null
        }
        Insert: {
          member_id: string
          school?: string | null
          studio_id: string
          updated_at?: string
          verified?: boolean
          verified_until?: string | null
        }
        Update: {
          member_id?: string
          school?: string | null
          studio_id?: string
          updated_at?: string
          verified?: boolean
          verified_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_students_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: true
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_students_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: true
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_students_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_students_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_tag_assignments: {
        Row: {
          created_at: string
          member_id: string
          studio_id: string
          tag_id: string
        }
        Insert: {
          created_at?: string
          member_id: string
          studio_id: string
          tag_id: string
        }
        Update: {
          created_at?: string
          member_id?: string
          studio_id?: string
          tag_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_tag_assignments_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tag_assignments_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tag_assignments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tag_assignments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tag_assignments_tag_id_fkey"
            columns: ["tag_id"]
            isOneToOne: false
            referencedRelation: "member_tags"
            referencedColumns: ["id"]
          },
        ]
      }
      member_tags: {
        Row: {
          color: string | null
          created_at: string
          id: string
          name: string
          studio_id: string
        }
        Insert: {
          color?: string | null
          created_at?: string
          id?: string
          name: string
          studio_id: string
        }
        Update: {
          color?: string | null
          created_at?: string
          id?: string
          name?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "member_tags_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tags_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      member_tasks: {
        Row: {
          assigned_role: string
          close_note: string | null
          closed_at: string | null
          contact_id: string | null
          contacted_at: string | null
          contacted_by: string | null
          created_at: string
          due_at: string | null
          id: string
          kind: string
          member_id: string
          reason: string | null
          status: string
          studio_id: string
          suggested_message: string | null
        }
        Insert: {
          assigned_role?: string
          close_note?: string | null
          closed_at?: string | null
          contact_id?: string | null
          contacted_at?: string | null
          contacted_by?: string | null
          created_at?: string
          due_at?: string | null
          id?: string
          kind: string
          member_id: string
          reason?: string | null
          status?: string
          studio_id: string
          suggested_message?: string | null
        }
        Update: {
          assigned_role?: string
          close_note?: string | null
          closed_at?: string | null
          contact_id?: string | null
          contacted_at?: string | null
          contacted_by?: string | null
          created_at?: string
          due_at?: string | null
          id?: string
          kind?: string
          member_id?: string
          reason?: string | null
          status?: string
          studio_id?: string
          suggested_message?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "member_tasks_contact_id_fkey"
            columns: ["contact_id"]
            isOneToOne: false
            referencedRelation: "member_contacts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tasks_contacted_by_fkey"
            columns: ["contacted_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tasks_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tasks_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tasks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "member_tasks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      members: {
        Row: {
          address: Json | null
          archived_at: string | null
          avatar_url: string | null
          created_at: string
          current_streak: number
          date_of_birth: string | null
          deleted_at: string | null
          desk_pay_blocked_at: string | null
          desk_pay_blocked_reason: string | null
          desk_pay_restored_at: string | null
          desk_pay_restored_by: string | null
          do_not_chase: boolean
          email: string
          email_status: string
          emergency_contact: Json | null
          first_name: string
          first_visit_at: string | null
          guide_seen_at: string | null
          health_band: string | null
          health_computed_at: string | null
          health_reason: string | null
          health_signals: Json
          hints_seen: Json
          id: string
          is_demo: boolean
          is_test_account: boolean
          joined_on: string
          last_name: string
          last_visit_at: string | null
          lifetime_visits: number
          marketing_answered_at: string | null
          marketing_opt_in: boolean
          marketing_token: string
          marketing_unsubscribed_at: string | null
          merged_at: string | null
          merged_into: string | null
          phone: string | null
          preferred_name: string | null
          push_marketing_opt_out: boolean
          referred_by: string | null
          reservation_fee_waived_at: string | null
          reservation_fee_waived_by: string | null
          reservation_fee_waived_note: string | null
          source: string | null
          status: Database["public"]["Enums"]["member_status"]
          studio_id: string
          updated_at: string
          user_id: string | null
          waiver_signed_at: string | null
        }
        Insert: {
          address?: Json | null
          archived_at?: string | null
          avatar_url?: string | null
          created_at?: string
          current_streak?: number
          date_of_birth?: string | null
          deleted_at?: string | null
          desk_pay_blocked_at?: string | null
          desk_pay_blocked_reason?: string | null
          desk_pay_restored_at?: string | null
          desk_pay_restored_by?: string | null
          do_not_chase?: boolean
          email: string
          email_status?: string
          emergency_contact?: Json | null
          first_name: string
          first_visit_at?: string | null
          guide_seen_at?: string | null
          health_band?: string | null
          health_computed_at?: string | null
          health_reason?: string | null
          health_signals?: Json
          hints_seen?: Json
          id?: string
          is_demo?: boolean
          is_test_account?: boolean
          joined_on?: string
          last_name: string
          last_visit_at?: string | null
          lifetime_visits?: number
          marketing_answered_at?: string | null
          marketing_opt_in?: boolean
          marketing_token?: string
          marketing_unsubscribed_at?: string | null
          merged_at?: string | null
          merged_into?: string | null
          phone?: string | null
          preferred_name?: string | null
          push_marketing_opt_out?: boolean
          referred_by?: string | null
          reservation_fee_waived_at?: string | null
          reservation_fee_waived_by?: string | null
          reservation_fee_waived_note?: string | null
          source?: string | null
          status?: Database["public"]["Enums"]["member_status"]
          studio_id: string
          updated_at?: string
          user_id?: string | null
          waiver_signed_at?: string | null
        }
        Update: {
          address?: Json | null
          archived_at?: string | null
          avatar_url?: string | null
          created_at?: string
          current_streak?: number
          date_of_birth?: string | null
          deleted_at?: string | null
          desk_pay_blocked_at?: string | null
          desk_pay_blocked_reason?: string | null
          desk_pay_restored_at?: string | null
          desk_pay_restored_by?: string | null
          do_not_chase?: boolean
          email?: string
          email_status?: string
          emergency_contact?: Json | null
          first_name?: string
          first_visit_at?: string | null
          guide_seen_at?: string | null
          health_band?: string | null
          health_computed_at?: string | null
          health_reason?: string | null
          health_signals?: Json
          hints_seen?: Json
          id?: string
          is_demo?: boolean
          is_test_account?: boolean
          joined_on?: string
          last_name?: string
          last_visit_at?: string | null
          lifetime_visits?: number
          marketing_answered_at?: string | null
          marketing_opt_in?: boolean
          marketing_token?: string
          marketing_unsubscribed_at?: string | null
          merged_at?: string | null
          merged_into?: string | null
          phone?: string | null
          preferred_name?: string | null
          push_marketing_opt_out?: boolean
          referred_by?: string | null
          reservation_fee_waived_at?: string | null
          reservation_fee_waived_by?: string | null
          reservation_fee_waived_note?: string | null
          source?: string | null
          status?: Database["public"]["Enums"]["member_status"]
          studio_id?: string
          updated_at?: string
          user_id?: string | null
          waiver_signed_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "members_desk_pay_restored_by_fkey"
            columns: ["desk_pay_restored_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_merged_into_fkey"
            columns: ["merged_into"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_merged_into_fkey"
            columns: ["merged_into"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      membership_events: {
        Row: {
          actor_user_id: string | null
          created_at: string
          effective_at: string
          from_status: Database["public"]["Enums"]["membership_status"] | null
          id: string
          membership_id: string
          metadata: Json
          studio_id: string
          to_status: Database["public"]["Enums"]["membership_status"] | null
          type: string
        }
        Insert: {
          actor_user_id?: string | null
          created_at?: string
          effective_at?: string
          from_status?: Database["public"]["Enums"]["membership_status"] | null
          id?: string
          membership_id: string
          metadata?: Json
          studio_id: string
          to_status?: Database["public"]["Enums"]["membership_status"] | null
          type: string
        }
        Update: {
          actor_user_id?: string | null
          created_at?: string
          effective_at?: string
          from_status?: Database["public"]["Enums"]["membership_status"] | null
          id?: string
          membership_id?: string
          metadata?: Json
          studio_id?: string
          to_status?: Database["public"]["Enums"]["membership_status"] | null
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "membership_events_actor_user_id_fkey"
            columns: ["actor_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "membership_events_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "membership_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "membership_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      membership_plans: {
        Row: {
          badge: string | null
          billing_interval:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count: number
          booking_window_days: number | null
          cancellation_notice_days: number
          commitment_months: number
          counts_for_conversion: boolean
          created_at: string
          credits: number | null
          credits_per_period: number | null
          currency: string
          description: string | null
          featured: boolean
          freeze_allowed: boolean
          group_book_within_days: number
          group_size: number | null
          id: string
          is_demo: boolean
          max_active_members: number | null
          max_bookings_per_day: number | null
          max_freeze_days: number | null
          max_sold: number | null
          name: string
          on_limit_reached: string
          peak_allowance: number | null
          peak_allowance_period: string
          price_cents: number
          private_pack: boolean
          private_session_type_id: string | null
          rescue_offer: string
          restrictions: Json
          sale_ends_at: string | null
          sale_starts_at: string | null
          show_remaining_below: number | null
          signup_fee_cents: number
          sort_order: number
          status: string
          stripe_price_id: string | null
          stripe_product_id: string | null
          studio_id: string
          type: Database["public"]["Enums"]["plan_type"]
          updated_at: string
          validity_days: number | null
          visibility: string
        }
        Insert: {
          badge?: string | null
          billing_interval?:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count?: number
          booking_window_days?: number | null
          cancellation_notice_days?: number
          commitment_months?: number
          counts_for_conversion?: boolean
          created_at?: string
          credits?: number | null
          credits_per_period?: number | null
          currency: string
          description?: string | null
          featured?: boolean
          freeze_allowed?: boolean
          group_book_within_days?: number
          group_size?: number | null
          id?: string
          is_demo?: boolean
          max_active_members?: number | null
          max_bookings_per_day?: number | null
          max_freeze_days?: number | null
          max_sold?: number | null
          name: string
          on_limit_reached?: string
          peak_allowance?: number | null
          peak_allowance_period?: string
          price_cents: number
          private_pack?: boolean
          private_session_type_id?: string | null
          rescue_offer?: string
          restrictions?: Json
          sale_ends_at?: string | null
          sale_starts_at?: string | null
          show_remaining_below?: number | null
          signup_fee_cents?: number
          sort_order?: number
          status?: string
          stripe_price_id?: string | null
          stripe_product_id?: string | null
          studio_id: string
          type: Database["public"]["Enums"]["plan_type"]
          updated_at?: string
          validity_days?: number | null
          visibility?: string
        }
        Update: {
          badge?: string | null
          billing_interval?:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count?: number
          booking_window_days?: number | null
          cancellation_notice_days?: number
          commitment_months?: number
          counts_for_conversion?: boolean
          created_at?: string
          credits?: number | null
          credits_per_period?: number | null
          currency?: string
          description?: string | null
          featured?: boolean
          freeze_allowed?: boolean
          group_book_within_days?: number
          group_size?: number | null
          id?: string
          is_demo?: boolean
          max_active_members?: number | null
          max_bookings_per_day?: number | null
          max_freeze_days?: number | null
          max_sold?: number | null
          name?: string
          on_limit_reached?: string
          peak_allowance?: number | null
          peak_allowance_period?: string
          price_cents?: number
          private_pack?: boolean
          private_session_type_id?: string | null
          rescue_offer?: string
          restrictions?: Json
          sale_ends_at?: string | null
          sale_starts_at?: string | null
          show_remaining_below?: number | null
          signup_fee_cents?: number
          sort_order?: number
          status?: string
          stripe_price_id?: string | null
          stripe_product_id?: string | null
          studio_id?: string
          type?: Database["public"]["Enums"]["plan_type"]
          updated_at?: string
          validity_days?: number | null
          visibility?: string
        }
        Relationships: [
          {
            foreignKeyName: "membership_plans_private_session_type_id_fkey"
            columns: ["private_session_type_id"]
            isOneToOne: false
            referencedRelation: "private_session_types"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "membership_plans_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "membership_plans_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      memberships: {
        Row: {
          auto_renew: boolean
          cancel_at: string | null
          cancel_at_period_end: boolean
          cancel_reason: string | null
          cancel_requested_at: string | null
          cancellation_reason: string | null
          cancelled_at: string | null
          complimentary: boolean
          complimentary_reason: string | null
          created_at: string
          credits_remaining: number | null
          credits_reset_at: string | null
          currency: string
          current_period_end: string | null
          current_period_start: string | null
          expires_on: string | null
          freeze_by_member: boolean
          freeze_days_used: number
          freeze_end: string | null
          freeze_start: string | null
          id: string
          is_demo: boolean
          last_charge_at: string | null
          last_charge_note: string | null
          last_charge_ok: boolean | null
          member_freeze_last_start: string | null
          member_id: string
          plan_id: string
          price_cents: number
          renewal_attempts: number
          renewal_blocked_at: string | null
          renewal_failed_at: string | null
          renews_on: string | null
          rescue_free_class_pending: boolean
          rescue_shown_at: string | null
          starts_on: string
          status: Database["public"]["Enums"]["membership_status"]
          stripe_customer_id: string | null
          stripe_subscription_id: string | null
          studio_id: string
          switch_requested_at: string | null
          switch_to_plan_id: string | null
          updated_at: string
        }
        Insert: {
          auto_renew?: boolean
          cancel_at?: string | null
          cancel_at_period_end?: boolean
          cancel_reason?: string | null
          cancel_requested_at?: string | null
          cancellation_reason?: string | null
          cancelled_at?: string | null
          complimentary?: boolean
          complimentary_reason?: string | null
          created_at?: string
          credits_remaining?: number | null
          credits_reset_at?: string | null
          currency: string
          current_period_end?: string | null
          current_period_start?: string | null
          expires_on?: string | null
          freeze_by_member?: boolean
          freeze_days_used?: number
          freeze_end?: string | null
          freeze_start?: string | null
          id?: string
          is_demo?: boolean
          last_charge_at?: string | null
          last_charge_note?: string | null
          last_charge_ok?: boolean | null
          member_freeze_last_start?: string | null
          member_id: string
          plan_id: string
          price_cents: number
          renewal_attempts?: number
          renewal_blocked_at?: string | null
          renewal_failed_at?: string | null
          renews_on?: string | null
          rescue_free_class_pending?: boolean
          rescue_shown_at?: string | null
          starts_on: string
          status: Database["public"]["Enums"]["membership_status"]
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          studio_id: string
          switch_requested_at?: string | null
          switch_to_plan_id?: string | null
          updated_at?: string
        }
        Update: {
          auto_renew?: boolean
          cancel_at?: string | null
          cancel_at_period_end?: boolean
          cancel_reason?: string | null
          cancel_requested_at?: string | null
          cancellation_reason?: string | null
          cancelled_at?: string | null
          complimentary?: boolean
          complimentary_reason?: string | null
          created_at?: string
          credits_remaining?: number | null
          credits_reset_at?: string | null
          currency?: string
          current_period_end?: string | null
          current_period_start?: string | null
          expires_on?: string | null
          freeze_by_member?: boolean
          freeze_days_used?: number
          freeze_end?: string | null
          freeze_start?: string | null
          id?: string
          is_demo?: boolean
          last_charge_at?: string | null
          last_charge_note?: string | null
          last_charge_ok?: boolean | null
          member_freeze_last_start?: string | null
          member_id?: string
          plan_id?: string
          price_cents?: number
          renewal_attempts?: number
          renewal_blocked_at?: string | null
          renewal_failed_at?: string | null
          renews_on?: string | null
          rescue_free_class_pending?: boolean
          rescue_shown_at?: string | null
          starts_on?: string
          status?: Database["public"]["Enums"]["membership_status"]
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          studio_id?: string
          switch_requested_at?: string | null
          switch_to_plan_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "memberships_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "memberships_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "memberships_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "memberships_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "memberships_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      message_templates: {
        Row: {
          body: string
          created_at: string
          id: string
          key: string
          note: string | null
          studio_id: string | null
          subject: string
          updated_at: string
        }
        Insert: {
          body: string
          created_at?: string
          id?: string
          key: string
          note?: string | null
          studio_id?: string | null
          subject: string
          updated_at?: string
        }
        Update: {
          body?: string
          created_at?: string
          id?: string
          key?: string
          note?: string | null
          studio_id?: string | null
          subject?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "message_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      message_threads: {
        Row: {
          created_at: string
          id: string
          last_member_read_at: string | null
          last_message_at: string | null
          last_staff_read_at: string | null
          member_id: string
          reply_token: string
          studio_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          last_member_read_at?: string | null
          last_message_at?: string | null
          last_staff_read_at?: string | null
          member_id: string
          reply_token?: string
          studio_id: string
        }
        Update: {
          created_at?: string
          id?: string
          last_member_read_at?: string | null
          last_message_at?: string | null
          last_staff_read_at?: string | null
          member_id?: string
          reply_token?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "message_threads_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_threads_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_threads_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_threads_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      messages: {
        Row: {
          body: string
          channel: Database["public"]["Enums"]["notif_channel"]
          created_at: string
          created_by: string | null
          error: string | null
          id: string
          member_id: string
          sent_at: string | null
          status: Database["public"]["Enums"]["message_status"]
          studio_id: string
          subject: string
          template_key: string | null
          updated_at: string
        }
        Insert: {
          body: string
          channel?: Database["public"]["Enums"]["notif_channel"]
          created_at?: string
          created_by?: string | null
          error?: string | null
          id?: string
          member_id: string
          sent_at?: string | null
          status?: Database["public"]["Enums"]["message_status"]
          studio_id: string
          subject: string
          template_key?: string | null
          updated_at?: string
        }
        Update: {
          body?: string
          channel?: Database["public"]["Enums"]["notif_channel"]
          created_at?: string
          created_by?: string | null
          error?: string | null
          id?: string
          member_id?: string
          sent_at?: string | null
          status?: Database["public"]["Enums"]["message_status"]
          studio_id?: string
          subject?: string
          template_key?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "messages_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      morning_briefs: {
        Row: {
          brief_date: string
          created_at: string
          generated_at: string
          id: string
          insight_ids: string[]
          metrics: Json
          opened_at: string | null
          studio_id: string
          summary: string
        }
        Insert: {
          brief_date: string
          created_at?: string
          generated_at?: string
          id?: string
          insight_ids?: string[]
          metrics?: Json
          opened_at?: string | null
          studio_id: string
          summary: string
        }
        Update: {
          brief_date?: string
          created_at?: string
          generated_at?: string
          id?: string
          insight_ids?: string[]
          metrics?: Json
          opened_at?: string | null
          studio_id?: string
          summary?: string
        }
        Relationships: [
          {
            foreignKeyName: "morning_briefs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "morning_briefs_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_config: {
        Row: {
          key: string
          note: string | null
          value: string
        }
        Insert: {
          key: string
          note?: string | null
          value: string
        }
        Update: {
          key?: string
          note?: string | null
          value?: string
        }
        Relationships: []
      }
      notification_preferences: {
        Row: {
          booking_email: boolean
          booking_push: boolean
          challenge_email: boolean
          challenge_push: boolean
          created_at: string
          credit_expiry_email: boolean
          marketing_email: boolean
          member_id: string
          milestone_email: boolean
          milestone_push: boolean
          reminder_email: boolean
          reminder_push: boolean
          sequence_email: boolean
          studio_id: string
          updated_at: string
          waitlist_email: boolean
          waitlist_push: boolean
        }
        Insert: {
          booking_email?: boolean
          booking_push?: boolean
          challenge_email?: boolean
          challenge_push?: boolean
          created_at?: string
          credit_expiry_email?: boolean
          marketing_email?: boolean
          member_id: string
          milestone_email?: boolean
          milestone_push?: boolean
          reminder_email?: boolean
          reminder_push?: boolean
          sequence_email?: boolean
          studio_id: string
          updated_at?: string
          waitlist_email?: boolean
          waitlist_push?: boolean
        }
        Update: {
          booking_email?: boolean
          booking_push?: boolean
          challenge_email?: boolean
          challenge_push?: boolean
          created_at?: string
          credit_expiry_email?: boolean
          marketing_email?: boolean
          member_id?: string
          milestone_email?: boolean
          milestone_push?: boolean
          reminder_email?: boolean
          reminder_push?: boolean
          sequence_email?: boolean
          studio_id?: string
          updated_at?: string
          waitlist_email?: boolean
          waitlist_push?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "notification_preferences_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: true
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_preferences_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: true
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_preferences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_preferences_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_render_warnings: {
        Row: {
          created_at: string
          id: number
          notification_id: string
          studio_id: string
          template_key: string
          token: string
        }
        Insert: {
          created_at?: string
          id?: never
          notification_id: string
          studio_id: string
          template_key: string
          token: string
        }
        Update: {
          created_at?: string
          id?: never
          notification_id?: string
          studio_id?: string
          template_key?: string
          token?: string
        }
        Relationships: [
          {
            foreignKeyName: "notification_render_warnings_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_render_warnings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_render_warnings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_templates: {
        Row: {
          html_body: string
          key: string
          note: string | null
          subject: string
          text_body: string
        }
        Insert: {
          html_body: string
          key: string
          note?: string | null
          subject: string
          text_body: string
        }
        Update: {
          html_body?: string
          key?: string
          note?: string | null
          subject?: string
          text_body?: string
        }
        Relationships: []
      }
      notification_templates_overrides: {
        Row: {
          body: string
          body_html: string
          body_text: string | null
          key: string
          studio_id: string
          subject: string
          updated_at: string
          updated_by: string | null
        }
        Insert: {
          body: string
          body_html: string
          body_text?: string | null
          key: string
          studio_id: string
          subject: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          body?: string
          body_html?: string
          body_text?: string | null
          key?: string
          studio_id?: string
          subject?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "notification_templates_overrides_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_templates_overrides_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_templates_overrides_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      notifications: {
        Row: {
          attempts: number
          bounced_at: string | null
          channel: Database["public"]["Enums"]["notif_channel"]
          claimed_at: string | null
          created_at: string
          dedupe_key: string
          delivered_at: string | null
          error: string | null
          failed_at: string | null
          id: string
          member_id: string | null
          net_request_id: number | null
          next_attempt_at: string | null
          payload: Json
          provider_message_id: string | null
          read_at: string | null
          recipient_type: string
          scheduled_for: string
          sent_at: string | null
          status: Database["public"]["Enums"]["notif_status"]
          studio_id: string
          template_key: string
          user_id: string | null
        }
        Insert: {
          attempts?: number
          bounced_at?: string | null
          channel: Database["public"]["Enums"]["notif_channel"]
          claimed_at?: string | null
          created_at?: string
          dedupe_key: string
          delivered_at?: string | null
          error?: string | null
          failed_at?: string | null
          id?: string
          member_id?: string | null
          net_request_id?: number | null
          next_attempt_at?: string | null
          payload?: Json
          provider_message_id?: string | null
          read_at?: string | null
          recipient_type: string
          scheduled_for: string
          sent_at?: string | null
          status?: Database["public"]["Enums"]["notif_status"]
          studio_id: string
          template_key: string
          user_id?: string | null
        }
        Update: {
          attempts?: number
          bounced_at?: string | null
          channel?: Database["public"]["Enums"]["notif_channel"]
          claimed_at?: string | null
          created_at?: string
          dedupe_key?: string
          delivered_at?: string | null
          error?: string | null
          failed_at?: string | null
          id?: string
          member_id?: string | null
          net_request_id?: number | null
          next_attempt_at?: string | null
          payload?: Json
          provider_message_id?: string | null
          read_at?: string | null
          recipient_type?: string
          scheduled_for?: string
          sent_at?: string | null
          status?: Database["public"]["Enums"]["notif_status"]
          studio_id?: string
          template_key?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "notifications_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      occurrence_events: {
        Row: {
          actor_user_id: string | null
          after: Json | null
          at: string
          before: Json | null
          id: string
          kind: string
          occurrence_id: string
          studio_id: string
        }
        Insert: {
          actor_user_id?: string | null
          after?: Json | null
          at?: string
          before?: Json | null
          id?: string
          kind: string
          occurrence_id: string
          studio_id: string
        }
        Update: {
          actor_user_id?: string | null
          after?: Json | null
          at?: string
          before?: Json | null
          id?: string
          kind?: string
          occurrence_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "occurrence_events_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "occurrence_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "occurrence_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      owner_actions: {
        Row: {
          basis: string | null
          campaign_id: string | null
          closed_at: string | null
          closed_by: string | null
          confidence: string | null
          created_at: string
          do_it: Json
          done_how: string | null
          draft: Json | null
          drafted_at: string | null
          due_on: string
          effort: string
          gain_high_cents: number | null
          gain_low_cents: number | null
          id: string
          key: string
          kind: string
          measure_before: Json | null
          measured_at: string | null
          metric: Json | null
          needs_choice: boolean
          result: Json | null
          review_id: string | null
          skip_cleared_at: string | null
          skip_reason: string | null
          skip_until: string | null
          status: string
          steps: Json
          studio_id: string
          title: string
          week: string
          why: string
          words: string
        }
        Insert: {
          basis?: string | null
          campaign_id?: string | null
          closed_at?: string | null
          closed_by?: string | null
          confidence?: string | null
          created_at?: string
          do_it?: Json
          done_how?: string | null
          draft?: Json | null
          drafted_at?: string | null
          due_on: string
          effort: string
          gain_high_cents?: number | null
          gain_low_cents?: number | null
          id?: string
          key: string
          kind: string
          measure_before?: Json | null
          measured_at?: string | null
          metric?: Json | null
          needs_choice?: boolean
          result?: Json | null
          review_id?: string | null
          skip_cleared_at?: string | null
          skip_reason?: string | null
          skip_until?: string | null
          status?: string
          steps?: Json
          studio_id: string
          title: string
          week: string
          why: string
          words: string
        }
        Update: {
          basis?: string | null
          campaign_id?: string | null
          closed_at?: string | null
          closed_by?: string | null
          confidence?: string | null
          created_at?: string
          do_it?: Json
          done_how?: string | null
          draft?: Json | null
          drafted_at?: string | null
          due_on?: string
          effort?: string
          gain_high_cents?: number | null
          gain_low_cents?: number | null
          id?: string
          key?: string
          kind?: string
          measure_before?: Json | null
          measured_at?: string | null
          metric?: Json | null
          needs_choice?: boolean
          result?: Json | null
          review_id?: string | null
          skip_cleared_at?: string | null
          skip_reason?: string | null
          skip_until?: string | null
          status?: string
          steps?: Json
          studio_id?: string
          title?: string
          week?: string
          why?: string
          words?: string
        }
        Relationships: [
          {
            foreignKeyName: "owner_actions_campaign_id_fkey"
            columns: ["campaign_id"]
            isOneToOne: false
            referencedRelation: "campaigns"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_actions_closed_by_fkey"
            columns: ["closed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_actions_review_id_fkey"
            columns: ["review_id"]
            isOneToOne: false
            referencedRelation: "owner_reviews"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_actions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_actions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      owner_chart_notes: {
        Row: {
          chart: string
          created_at: string
          note: string
          studio_id: string
          week: string
        }
        Insert: {
          chart: string
          created_at?: string
          note: string
          studio_id: string
          week: string
        }
        Update: {
          chart?: string
          created_at?: string
          note?: string
          studio_id?: string
          week?: string
        }
        Relationships: [
          {
            foreignKeyName: "owner_chart_notes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_chart_notes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      owner_reviews: {
        Row: {
          asked_by: string | null
          asked_on: string
          attempts: number
          created_at: string
          error: string | null
          facts: Json
          finished_at: string | null
          id: string
          net_request_id: number | null
          notes_request_id: number | null
          notes_status: string
          removed: Json
          source: string
          status: string
          studio_id: string
          summary: string | null
          week: string
        }
        Insert: {
          asked_by?: string | null
          asked_on: string
          attempts?: number
          created_at?: string
          error?: string | null
          facts?: Json
          finished_at?: string | null
          id?: string
          net_request_id?: number | null
          notes_request_id?: number | null
          notes_status?: string
          removed?: Json
          source: string
          status?: string
          studio_id: string
          summary?: string | null
          week: string
        }
        Update: {
          asked_by?: string | null
          asked_on?: string
          attempts?: number
          created_at?: string
          error?: string | null
          facts?: Json
          finished_at?: string | null
          id?: string
          net_request_id?: number | null
          notes_request_id?: number | null
          notes_status?: string
          removed?: Json
          source?: string
          status?: string
          studio_id?: string
          summary?: string | null
          week?: string
        }
        Relationships: [
          {
            foreignKeyName: "owner_reviews_asked_by_fkey"
            columns: ["asked_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_reviews_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_reviews_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      pay_periods: {
        Row: {
          closed_at: string | null
          closed_by: string | null
          created_at: string
          ends_on: string
          id: string
          is_demo: boolean
          starts_on: string
          status: Database["public"]["Enums"]["pay_period_status"]
          studio_id: string
        }
        Insert: {
          closed_at?: string | null
          closed_by?: string | null
          created_at?: string
          ends_on: string
          id?: string
          is_demo?: boolean
          starts_on: string
          status?: Database["public"]["Enums"]["pay_period_status"]
          studio_id: string
        }
        Update: {
          closed_at?: string | null
          closed_by?: string | null
          created_at?: string
          ends_on?: string
          id?: string
          is_demo?: boolean
          starts_on?: string
          status?: Database["public"]["Enums"]["pay_period_status"]
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "pay_periods_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "pay_periods_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      payment_refunds: {
        Row: {
          amount_cents: number
          created_at: string
          currency: string
          failure_code: string | null
          id: string
          is_demo: boolean
          member_id: string | null
          method: string
          note: string | null
          payment_id: string
          reason: string | null
          reference: string | null
          refunded_by: string | null
          settled_at: string | null
          status: string
          studio_id: string
          xendit_refund_id: string | null
        }
        Insert: {
          amount_cents: number
          created_at?: string
          currency: string
          failure_code?: string | null
          id?: string
          is_demo?: boolean
          member_id?: string | null
          method: string
          note?: string | null
          payment_id: string
          reason?: string | null
          reference?: string | null
          refunded_by?: string | null
          settled_at?: string | null
          status?: string
          studio_id: string
          xendit_refund_id?: string | null
        }
        Update: {
          amount_cents?: number
          created_at?: string
          currency?: string
          failure_code?: string | null
          id?: string
          is_demo?: boolean
          member_id?: string | null
          method?: string
          note?: string | null
          payment_id?: string
          reason?: string | null
          reference?: string | null
          refunded_by?: string | null
          settled_at?: string | null
          status?: string
          studio_id?: string
          xendit_refund_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "payment_refunds_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_refunds_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_refunds_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_refunds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_refunds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      payments: {
        Row: {
          amount_cents: number
          attempt_count: number
          bestie_group_id: string | null
          booking_id: string | null
          card_brand: string | null
          card_last4: string | null
          created_at: string
          credit_applied_cents: number
          currency: string
          description: string | null
          discount_cents: number | null
          discount_code: string | null
          discount_code_use_id: string | null
          failure_code: string | null
          failure_message: string | null
          gift_card_id: string | null
          group_purchase_id: string | null
          id: string
          invoice_no: string | null
          is_demo: boolean
          kind: string | null
          list_price_cents: number | null
          member_id: string | null
          membership_id: string | null
          method: string | null
          method_note: string | null
          next_retry_at: string | null
          paid_at: string | null
          product_order_id: string | null
          promo_code_id: string | null
          promotion_id: string | null
          provider: Database["public"]["Enums"]["payment_provider"]
          received_by: string | null
          recorded_by: string | null
          reference: string | null
          refund_reason: string | null
          refunded_at: string | null
          refunded_cents: number
          source: string | null
          status: Database["public"]["Enums"]["payment_status"]
          stripe_charge_id: string | null
          stripe_invoice_id: string | null
          stripe_payment_intent_id: string | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          amount_cents: number
          attempt_count?: number
          bestie_group_id?: string | null
          booking_id?: string | null
          card_brand?: string | null
          card_last4?: string | null
          created_at?: string
          credit_applied_cents?: number
          currency: string
          description?: string | null
          discount_cents?: number | null
          discount_code?: string | null
          discount_code_use_id?: string | null
          failure_code?: string | null
          failure_message?: string | null
          gift_card_id?: string | null
          group_purchase_id?: string | null
          id?: string
          invoice_no?: string | null
          is_demo?: boolean
          kind?: string | null
          list_price_cents?: number | null
          member_id?: string | null
          membership_id?: string | null
          method?: string | null
          method_note?: string | null
          next_retry_at?: string | null
          paid_at?: string | null
          product_order_id?: string | null
          promo_code_id?: string | null
          promotion_id?: string | null
          provider?: Database["public"]["Enums"]["payment_provider"]
          received_by?: string | null
          recorded_by?: string | null
          reference?: string | null
          refund_reason?: string | null
          refunded_at?: string | null
          refunded_cents?: number
          source?: string | null
          status: Database["public"]["Enums"]["payment_status"]
          stripe_charge_id?: string | null
          stripe_invoice_id?: string | null
          stripe_payment_intent_id?: string | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          attempt_count?: number
          bestie_group_id?: string | null
          booking_id?: string | null
          card_brand?: string | null
          card_last4?: string | null
          created_at?: string
          credit_applied_cents?: number
          currency?: string
          description?: string | null
          discount_cents?: number | null
          discount_code?: string | null
          discount_code_use_id?: string | null
          failure_code?: string | null
          failure_message?: string | null
          gift_card_id?: string | null
          group_purchase_id?: string | null
          id?: string
          invoice_no?: string | null
          is_demo?: boolean
          kind?: string | null
          list_price_cents?: number | null
          member_id?: string | null
          membership_id?: string | null
          method?: string | null
          method_note?: string | null
          next_retry_at?: string | null
          paid_at?: string | null
          product_order_id?: string | null
          promo_code_id?: string | null
          promotion_id?: string | null
          provider?: Database["public"]["Enums"]["payment_provider"]
          received_by?: string | null
          recorded_by?: string | null
          reference?: string | null
          refund_reason?: string | null
          refunded_at?: string | null
          refunded_cents?: number
          source?: string | null
          status?: Database["public"]["Enums"]["payment_status"]
          stripe_charge_id?: string | null
          stripe_invoice_id?: string | null
          stripe_payment_intent_id?: string | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "payments_bestie_group_id_fkey"
            columns: ["bestie_group_id"]
            isOneToOne: false
            referencedRelation: "bestie_groups"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_discount_code_use_id_fkey"
            columns: ["discount_code_use_id"]
            isOneToOne: false
            referencedRelation: "discount_code_uses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_gift_card_fk"
            columns: ["gift_card_id"]
            isOneToOne: false
            referencedRelation: "gift_cards"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_group_purchase_id_fkey"
            columns: ["group_purchase_id"]
            isOneToOne: false
            referencedRelation: "group_purchases"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_product_order_id_fkey"
            columns: ["product_order_id"]
            isOneToOne: false
            referencedRelation: "product_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_promo_fk"
            columns: ["promo_code_id"]
            isOneToOne: false
            referencedRelation: "promo_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_promotion_id_fkey"
            columns: ["promotion_id"]
            isOneToOne: false
            referencedRelation: "plan_promotions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_recorded_by_fkey"
            columns: ["recorded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      peak_allowance_ledger: {
        Row: {
          actor_user_id: string | null
          booking_id: string
          created_at: string
          delta: number
          id: string
          is_demo: boolean
          member_id: string
          membership_id: string
          period_end: string
          period_start: string
          reason: string
          studio_id: string
        }
        Insert: {
          actor_user_id?: string | null
          booking_id: string
          created_at?: string
          delta: number
          id?: string
          is_demo?: boolean
          member_id: string
          membership_id: string
          period_end: string
          period_start: string
          reason: string
          studio_id: string
        }
        Update: {
          actor_user_id?: string | null
          booking_id?: string
          created_at?: string
          delta?: number
          id?: string
          is_demo?: boolean
          member_id?: string
          membership_id?: string
          period_end?: string
          period_start?: string
          reason?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "peak_allowance_ledger_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_allowance_ledger_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_allowance_ledger_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_allowance_ledger_membership_id_fkey"
            columns: ["membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_allowance_ledger_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_allowance_ledger_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      peak_windows: {
        Row: {
          created_at: string
          day_of_week: number
          ends_at: string
          id: string
          is_demo: boolean
          starts_at: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          day_of_week: number
          ends_at: string
          id?: string
          is_demo?: boolean
          starts_at: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          day_of_week?: number
          ends_at?: string
          id?: string
          is_demo?: boolean
          starts_at?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "peak_windows_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "peak_windows_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_promotions: {
        Row: {
          archived_at: string | null
          created_at: string
          created_by: string | null
          ended_at: string | null
          ends_on: string
          id: string
          name: string
          pct: number
          plan_ids: string[]
          starts_on: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          archived_at?: string | null
          created_at?: string
          created_by?: string | null
          ended_at?: string | null
          ends_on: string
          id?: string
          name: string
          pct: number
          plan_ids?: string[]
          starts_on: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          archived_at?: string | null
          created_at?: string
          created_by?: string | null
          ended_at?: string | null
          ends_on?: string
          id?: string
          name?: string
          pct?: number
          plan_ids?: string[]
          starts_on?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "plan_promotions_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_promotions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_promotions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_templates: {
        Row: {
          billing_interval:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count: number
          booking_window_days: number | null
          cancellation_notice_days: number
          commitment_months: number
          created_at: string
          credits: number | null
          credits_per_period: number | null
          description: string | null
          freeze_allowed: boolean
          id: string
          max_bookings_per_day: number | null
          max_freeze_days: number | null
          name: string
          price_cents: number | null
          restrictions: Json
          signup_fee_cents: number
          sort_order: number
          studio_id: string | null
          type: Database["public"]["Enums"]["plan_type"]
          validity_days: number | null
          visibility: string
        }
        Insert: {
          billing_interval?:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count?: number
          booking_window_days?: number | null
          cancellation_notice_days?: number
          commitment_months?: number
          created_at?: string
          credits?: number | null
          credits_per_period?: number | null
          description?: string | null
          freeze_allowed?: boolean
          id?: string
          max_bookings_per_day?: number | null
          max_freeze_days?: number | null
          name: string
          price_cents?: number | null
          restrictions?: Json
          signup_fee_cents?: number
          sort_order?: number
          studio_id?: string | null
          type: Database["public"]["Enums"]["plan_type"]
          validity_days?: number | null
          visibility?: string
        }
        Update: {
          billing_interval?:
            | Database["public"]["Enums"]["billing_interval"]
            | null
          billing_interval_count?: number
          booking_window_days?: number | null
          cancellation_notice_days?: number
          commitment_months?: number
          created_at?: string
          credits?: number | null
          credits_per_period?: number | null
          description?: string | null
          freeze_allowed?: boolean
          id?: string
          max_bookings_per_day?: number | null
          max_freeze_days?: number | null
          name?: string
          price_cents?: number | null
          restrictions?: Json
          signup_fee_cents?: number
          sort_order?: number
          studio_id?: string | null
          type?: Database["public"]["Enums"]["plan_type"]
          validity_days?: number | null
          visibility?: string
        }
        Relationships: [
          {
            foreignKeyName: "plan_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_templates_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      platform_admins: {
        Row: {
          created_at: string
          email: string
          note: string | null
          user_id: string
        }
        Insert: {
          created_at?: string
          email: string
          note?: string | null
          user_id: string
        }
        Update: {
          created_at?: string
          email?: string
          note?: string | null
          user_id?: string
        }
        Relationships: []
      }
      platform_subscriptions: {
        Row: {
          cancelled_at: string | null
          comp_note: string | null
          comp_set_at: string | null
          comp_set_by: string | null
          created_at: string
          currency: string
          current_period_end: string | null
          grace_ends_at: string | null
          id: string
          locked_at: string | null
          price_cents: number
          status: Database["public"]["Enums"]["platform_status"]
          stripe_customer_id: string | null
          stripe_subscription_id: string | null
          studio_id: string
          trial_ends_at: string
          updated_at: string
        }
        Insert: {
          cancelled_at?: string | null
          comp_note?: string | null
          comp_set_at?: string | null
          comp_set_by?: string | null
          created_at?: string
          currency?: string
          current_period_end?: string | null
          grace_ends_at?: string | null
          id?: string
          locked_at?: string | null
          price_cents?: number
          status?: Database["public"]["Enums"]["platform_status"]
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          studio_id: string
          trial_ends_at: string
          updated_at?: string
        }
        Update: {
          cancelled_at?: string | null
          comp_note?: string | null
          comp_set_at?: string | null
          comp_set_by?: string | null
          created_at?: string
          currency?: string
          current_period_end?: string | null
          grace_ends_at?: string | null
          id?: string
          locked_at?: string | null
          price_cents?: number
          status?: Database["public"]["Enums"]["platform_status"]
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          studio_id?: string
          trial_ends_at?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "platform_subscriptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "platform_subscriptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      private_session_types: {
        Row: {
          active: boolean
          coach_pay_cents: number
          created_at: string
          duration_min: number
          id: string
          name: string
          people: number
          price_cents: number
          sort: number
          studio_id: string
        }
        Insert: {
          active?: boolean
          coach_pay_cents: number
          created_at?: string
          duration_min: number
          id?: string
          name: string
          people: number
          price_cents: number
          sort?: number
          studio_id: string
        }
        Update: {
          active?: boolean
          coach_pay_cents?: number
          created_at?: string
          duration_min?: number
          id?: string
          name?: string
          people?: number
          price_cents?: number
          sort?: number
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "private_session_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "private_session_types_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      product_orders: {
        Row: {
          channel: string
          collected_at: string | null
          collected_by: string | null
          created_at: string
          created_by: string | null
          currency: string
          id: string
          member_id: string | null
          product_id: string
          quantity: number
          status: string
          studio_id: string
          unit_price_cents: number
          updated_at: string
        }
        Insert: {
          channel: string
          collected_at?: string | null
          collected_by?: string | null
          created_at?: string
          created_by?: string | null
          currency: string
          id?: string
          member_id?: string | null
          product_id: string
          quantity: number
          status?: string
          studio_id: string
          unit_price_cents: number
          updated_at?: string
        }
        Update: {
          channel?: string
          collected_at?: string | null
          collected_by?: string | null
          created_at?: string
          created_by?: string | null
          currency?: string
          id?: string
          member_id?: string | null
          product_id?: string
          quantity?: number
          status?: string
          studio_id?: string
          unit_price_cents?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "product_orders_collected_by_fkey"
            columns: ["collected_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_orders_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      products: {
        Row: {
          created_at: string
          currency: string
          description: string | null
          id: string
          low_stock_threshold: number | null
          name: string
          photo_url: string | null
          price_cents: number
          sort_order: number
          status: string
          stock: number
          studio_id: string
          track_stock: boolean
          updated_at: string
        }
        Insert: {
          created_at?: string
          currency: string
          description?: string | null
          id?: string
          low_stock_threshold?: number | null
          name: string
          photo_url?: string | null
          price_cents: number
          sort_order?: number
          status?: string
          stock?: number
          studio_id: string
          track_stock?: boolean
          updated_at?: string
        }
        Update: {
          created_at?: string
          currency?: string
          description?: string | null
          id?: string
          low_stock_threshold?: number | null
          name?: string
          photo_url?: string | null
          price_cents?: number
          sort_order?: number
          status?: string
          stock?: number
          studio_id?: string
          track_stock?: boolean
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "products_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_url: string | null
          created_at: string
          email: string
          full_name: string | null
          id: string
          phone: string | null
          updated_at: string
        }
        Insert: {
          avatar_url?: string | null
          created_at?: string
          email: string
          full_name?: string | null
          id: string
          phone?: string | null
          updated_at?: string
        }
        Update: {
          avatar_url?: string | null
          created_at?: string
          email?: string
          full_name?: string | null
          id?: string
          phone?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      promo_codes: {
        Row: {
          applies_to_plans: Json
          code: string
          created_at: string
          discount_type: string
          discount_value: number
          ends_at: string | null
          id: string
          max_redemptions: number | null
          per_member_limit: number
          redemption_count: number
          starts_at: string | null
          status: string
          stripe_coupon_id: string | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          applies_to_plans?: Json
          code: string
          created_at?: string
          discount_type: string
          discount_value: number
          ends_at?: string | null
          id?: string
          max_redemptions?: number | null
          per_member_limit?: number
          redemption_count?: number
          starts_at?: string | null
          status?: string
          stripe_coupon_id?: string | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          applies_to_plans?: Json
          code?: string
          created_at?: string
          discount_type?: string
          discount_value?: number
          ends_at?: string | null
          id?: string
          max_redemptions?: number | null
          per_member_limit?: number
          redemption_count?: number
          starts_at?: string | null
          status?: string
          stripe_coupon_id?: string | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "promo_codes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_codes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      promo_redemptions: {
        Row: {
          created_at: string
          id: string
          member_id: string
          payment_id: string | null
          promo_code_id: string
          studio_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          member_id: string
          payment_id?: string | null
          promo_code_id: string
          studio_id: string
        }
        Update: {
          created_at?: string
          id?: string
          member_id?: string
          payment_id?: string | null
          promo_code_id?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "promo_redemptions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_redemptions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_redemptions_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_redemptions_promo_code_id_fkey"
            columns: ["promo_code_id"]
            isOneToOne: false
            referencedRelation: "promo_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_redemptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "promo_redemptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      public_schedule_cache: {
        Row: {
          computed_at: string
          days: number
          payload: Json
          slug: string
        }
        Insert: {
          computed_at?: string
          days: number
          payload: Json
          slug: string
        }
        Update: {
          computed_at?: string
          days?: number
          payload?: Json
          slug?: string
        }
        Relationships: []
      }
      public_schedule_checks: {
        Row: {
          at: string
          error: string | null
          id: number
          mode: string | null
          ms: number | null
          ok: boolean
          slow: boolean
          studio_id: string
        }
        Insert: {
          at: string
          error?: string | null
          id?: number
          mode?: string | null
          ms?: number | null
          ok: boolean
          slow?: boolean
          studio_id: string
        }
        Update: {
          at?: string
          error?: string | null
          id?: number
          mode?: string | null
          ms?: number | null
          ok?: boolean
          slow?: boolean
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "public_schedule_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "public_schedule_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      public_schedule_dirty: {
        Row: {
          marked_at: string
          slug: string
        }
        Insert: {
          marked_at?: string
          slug: string
        }
        Update: {
          marked_at?: string
          slug?: string
        }
        Relationships: []
      }
      public_schedule_health: {
        Row: {
          alerted: boolean
          bad_streak: number
          failing: boolean
          failing_since: string | null
          last_alert_at: string | null
          last_checked_at: string | null
          last_error: string | null
          last_mode: string | null
          last_ms: number | null
          studio_id: string
        }
        Insert: {
          alerted?: boolean
          bad_streak?: number
          failing?: boolean
          failing_since?: string | null
          last_alert_at?: string | null
          last_checked_at?: string | null
          last_error?: string | null
          last_mode?: string | null
          last_ms?: number | null
          studio_id: string
        }
        Update: {
          alerted?: boolean
          bad_streak?: number
          failing?: boolean
          failing_since?: string | null
          last_alert_at?: string | null
          last_checked_at?: string | null
          last_error?: string | null
          last_mode?: string | null
          last_ms?: number | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "public_schedule_health_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "public_schedule_health_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      public_schedule_probes: {
        Row: {
          done: boolean
          id: number
          request_id: number
          sent_at: string
          studio_id: string
        }
        Insert: {
          done?: boolean
          id?: number
          request_id: number
          sent_at?: string
          studio_id: string
        }
        Update: {
          done?: boolean
          id?: number
          request_id?: number
          sent_at?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "public_schedule_probes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "public_schedule_probes_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      push_broadcast_recipients: {
        Row: {
          broadcast_id: string
          created_at: string
          decided_at: string | null
          member_id: string
          outcome: string
          skip_reason: string | null
          studio_id: string
          tapped_at: string | null
          user_id: string | null
        }
        Insert: {
          broadcast_id: string
          created_at?: string
          decided_at?: string | null
          member_id: string
          outcome?: string
          skip_reason?: string | null
          studio_id: string
          tapped_at?: string | null
          user_id?: string | null
        }
        Update: {
          broadcast_id?: string
          created_at?: string
          decided_at?: string | null
          member_id?: string
          outcome?: string
          skip_reason?: string | null
          studio_id?: string
          tapped_at?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "push_broadcast_recipients_broadcast_id_fkey"
            columns: ["broadcast_id"]
            isOneToOne: false
            referencedRelation: "push_broadcasts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcast_recipients_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcast_recipients_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcast_recipients_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcast_recipients_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      push_broadcasts: {
        Row: {
          audience: Json
          audience_label: string
          body: string
          cancelled_at: string | null
          cancelled_by: string | null
          created_at: string
          created_by: string | null
          fired_at: string | null
          id: string
          link_kind: string
          link_plan_id: string | null
          link_url: string
          quiet_shifted: boolean
          scheduled_count: number
          send_at: string
          sent_count: number | null
          skipped_count: number | null
          status: string
          studio_id: string
          title: string
          updated_at: string
        }
        Insert: {
          audience: Json
          audience_label: string
          body: string
          cancelled_at?: string | null
          cancelled_by?: string | null
          created_at?: string
          created_by?: string | null
          fired_at?: string | null
          id?: string
          link_kind?: string
          link_plan_id?: string | null
          link_url: string
          quiet_shifted?: boolean
          scheduled_count?: number
          send_at: string
          sent_count?: number | null
          skipped_count?: number | null
          status?: string
          studio_id: string
          title: string
          updated_at?: string
        }
        Update: {
          audience?: Json
          audience_label?: string
          body?: string
          cancelled_at?: string | null
          cancelled_by?: string | null
          created_at?: string
          created_by?: string | null
          fired_at?: string | null
          id?: string
          link_kind?: string
          link_plan_id?: string | null
          link_url?: string
          quiet_shifted?: boolean
          scheduled_count?: number
          send_at?: string
          sent_count?: number | null
          skipped_count?: number | null
          status?: string
          studio_id?: string
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "push_broadcasts_link_plan_id_fkey"
            columns: ["link_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcasts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_broadcasts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      push_deliveries: {
        Row: {
          collapse_key: string
          created_at: string
          device_token_id: string
          finished_at: string | null
          id: string
          net_request_id: number | null
          outbox_id: string
          reason: string | null
          status: string
          studio_id: string
        }
        Insert: {
          collapse_key: string
          created_at?: string
          device_token_id: string
          finished_at?: string | null
          id?: string
          net_request_id?: number | null
          outbox_id: string
          reason?: string | null
          status: string
          studio_id: string
        }
        Update: {
          collapse_key?: string
          created_at?: string
          device_token_id?: string
          finished_at?: string | null
          id?: string
          net_request_id?: number | null
          outbox_id?: string
          reason?: string | null
          status?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "push_deliveries_device_token_id_fkey"
            columns: ["device_token_id"]
            isOneToOne: false
            referencedRelation: "device_tokens"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_deliveries_outbox_id_fkey"
            columns: ["outbox_id"]
            isOneToOne: false
            referencedRelation: "push_outbox"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_deliveries_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_deliveries_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      push_outbox: {
        Row: {
          broadcast_id: string | null
          created_at: string
          dedupe_key: string
          done_at: string | null
          id: string
          notification_id: string | null
          payload: Json
          scheduled_for: string
          skip_reason: string | null
          status: string
          studio_id: string
          template_key: string
          user_id: string
        }
        Insert: {
          broadcast_id?: string | null
          created_at?: string
          dedupe_key: string
          done_at?: string | null
          id?: string
          notification_id?: string | null
          payload?: Json
          scheduled_for?: string
          skip_reason?: string | null
          status?: string
          studio_id: string
          template_key: string
          user_id: string
        }
        Update: {
          broadcast_id?: string | null
          created_at?: string
          dedupe_key?: string
          done_at?: string | null
          id?: string
          notification_id?: string | null
          payload?: Json
          scheduled_for?: string
          skip_reason?: string | null
          status?: string
          studio_id?: string
          template_key?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "push_outbox_broadcast_id_fkey"
            columns: ["broadcast_id"]
            isOneToOne: false
            referencedRelation: "push_broadcasts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_outbox_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_outbox_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_outbox_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      push_subscriptions: {
        Row: {
          auth: string
          created_at: string
          endpoint: string
          id: string
          last_used_at: string | null
          member_id: string | null
          p256dh: string
          revoked_at: string | null
          studio_id: string
          user_agent: string | null
          user_id: string | null
        }
        Insert: {
          auth: string
          created_at?: string
          endpoint: string
          id?: string
          last_used_at?: string | null
          member_id?: string | null
          p256dh: string
          revoked_at?: string | null
          studio_id: string
          user_agent?: string | null
          user_id?: string | null
        }
        Update: {
          auth?: string
          created_at?: string
          endpoint?: string
          id?: string
          last_used_at?: string | null
          member_id?: string | null
          p256dh?: string
          revoked_at?: string | null
          studio_id?: string
          user_agent?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "push_subscriptions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_subscriptions_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_subscriptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_subscriptions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "push_subscriptions_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      refunds: {
        Row: {
          amount_cents: number
          created_at: string
          created_by: string | null
          id: string
          payment_id: string
          reason: string
          stripe_refund_id: string | null
          studio_id: string
        }
        Insert: {
          amount_cents: number
          created_at?: string
          created_by?: string | null
          id?: string
          payment_id: string
          reason: string
          stripe_refund_id?: string | null
          studio_id: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          created_by?: string | null
          id?: string
          payment_id?: string
          reason?: string
          stripe_refund_id?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "refunds_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "refunds_payment_id_fkey"
            columns: ["payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "refunds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "refunds_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      resend_webhook_inbox: {
        Row: {
          email: string | null
          event_type: string
          id: string
          provider_message_id: string | null
          raw: Json | null
          received_at: string
        }
        Insert: {
          email?: string | null
          event_type: string
          id?: string
          provider_message_id?: string | null
          raw?: Json | null
          received_at?: string
        }
        Update: {
          email?: string | null
          event_type?: string
          id?: string
          provider_message_id?: string | null
          raw?: Json | null
          received_at?: string
        }
        Relationships: []
      }
      rooms: {
        Row: {
          capacity: number
          color: string | null
          created_at: string
          id: string
          is_demo: boolean
          location_id: string
          name: string
          status: string
          studio_id: string
          updated_at: string
        }
        Insert: {
          capacity: number
          color?: string | null
          created_at?: string
          id?: string
          is_demo?: boolean
          location_id: string
          name: string
          status?: string
          studio_id: string
          updated_at?: string
        }
        Update: {
          capacity?: number
          color?: string | null
          created_at?: string
          id?: string
          is_demo?: boolean
          location_id?: string
          name?: string
          status?: string
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "rooms_location_id_fkey"
            columns: ["location_id"]
            isOneToOne: false
            referencedRelation: "locations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rooms_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "rooms_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      roster_confirmations: {
        Row: {
          carried_at: string | null
          classes_at_notify: number
          confirmed_at: string | null
          id: string
          instructor_id: string
          month: string
          notified_at: string | null
          studio_id: string
        }
        Insert: {
          carried_at?: string | null
          classes_at_notify?: number
          confirmed_at?: string | null
          id?: string
          instructor_id: string
          month: string
          notified_at?: string | null
          studio_id: string
        }
        Update: {
          carried_at?: string | null
          classes_at_notify?: number
          confirmed_at?: string | null
          id?: string
          instructor_id?: string
          month?: string
          notified_at?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "roster_confirmations_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "roster_confirmations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "roster_confirmations_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      schedule_publications: {
        Row: {
          auto: boolean
          classes: number
          coaches_told_at: string | null
          id: string
          month: string
          open_shifts: number
          opened_early: boolean
          published_at: string
          published_by: string | null
          studio_id: string
        }
        Insert: {
          auto?: boolean
          classes?: number
          coaches_told_at?: string | null
          id?: string
          month: string
          open_shifts?: number
          opened_early?: boolean
          published_at?: string
          published_by?: string | null
          studio_id: string
        }
        Update: {
          auto?: boolean
          classes?: number
          coaches_told_at?: string | null
          id?: string
          month?: string
          open_shifts?: number
          opened_early?: boolean
          published_at?: string
          published_by?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "schedule_publications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "schedule_publications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      shift_applications: {
        Row: {
          applied_at: string
          approved_at: string | null
          created_at: string
          decided_at: string | null
          decided_by: string | null
          id: string
          instructor_id: string
          note: string | null
          occurrence_id: string
          over_cap: boolean
          status: string
          studio_id: string
          updated_at: string
          withdrawal_notice_hours: number | null
          withdrawn_at: string | null
        }
        Insert: {
          applied_at?: string
          approved_at?: string | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          instructor_id: string
          note?: string | null
          occurrence_id: string
          over_cap?: boolean
          status?: string
          studio_id: string
          updated_at?: string
          withdrawal_notice_hours?: number | null
          withdrawn_at?: string | null
        }
        Update: {
          applied_at?: string
          approved_at?: string | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          instructor_id?: string
          note?: string | null
          occurrence_id?: string
          over_cap?: boolean
          status?: string
          studio_id?: string
          updated_at?: string
          withdrawal_notice_hours?: number | null
          withdrawn_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "shift_applications_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "shift_applications_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "shift_applications_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "shift_applications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "shift_applications_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_movements: {
        Row: {
          created_at: string
          created_by: string | null
          delta: number
          id: string
          note: string | null
          order_id: string | null
          product_id: string
          reason: string
          studio_id: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          delta: number
          id?: string
          note?: string | null
          order_id?: string | null
          product_id: string
          reason: string
          studio_id: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          delta?: number
          id?: string
          note?: string | null
          order_id?: string | null
          product_id?: string
          reason?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "stock_movements_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_movements_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "product_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_movements_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_movements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_movements_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      stripe_config: {
        Row: {
          key: string
          note: string | null
          value: string
        }
        Insert: {
          key: string
          note?: string | null
          value: string
        }
        Update: {
          key?: string
          note?: string | null
          value?: string
        }
        Relationships: []
      }
      stripe_events: {
        Row: {
          created_at: string
          error: string | null
          id: string
          payload: Json
          processed_at: string | null
          stripe_account_id: string | null
          studio_id: string | null
          type: string
        }
        Insert: {
          created_at?: string
          error?: string | null
          id: string
          payload: Json
          processed_at?: string | null
          stripe_account_id?: string | null
          studio_id?: string | null
          type: string
        }
        Update: {
          created_at?: string
          error?: string | null
          id?: string
          payload?: Json
          processed_at?: string | null
          stripe_account_id?: string | null
          studio_id?: string | null
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "stripe_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stripe_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      stripe_oauth_states: {
        Row: {
          created_at: string
          created_by: string | null
          expires_at: string
          state: string
          studio_id: string
          used_at: string | null
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          expires_at?: string
          state: string
          studio_id: string
          used_at?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          expires_at?: string
          state?: string
          studio_id?: string
          used_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "stripe_oauth_states_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stripe_oauth_states_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stripe_oauth_states_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      student_checks: {
        Row: {
          created_at: string
          decided_at: string | null
          decided_by: string | null
          decided_via: string | null
          id: string
          id_expires_on: string | null
          member_id: string
          photo_at: string | null
          photo_path: string | null
          school: string | null
          school_chosen: string | null
          school_read: string | null
          staff_reason: string | null
          status: string
          studio_id: string
          verified_until: string | null
        }
        Insert: {
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decided_via?: string | null
          id?: string
          id_expires_on?: string | null
          member_id: string
          photo_at?: string | null
          photo_path?: string | null
          school?: string | null
          school_chosen?: string | null
          school_read?: string | null
          staff_reason?: string | null
          status?: string
          studio_id: string
          verified_until?: string | null
        }
        Update: {
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decided_via?: string | null
          id?: string
          id_expires_on?: string | null
          member_id?: string
          photo_at?: string | null
          photo_path?: string | null
          school?: string | null
          school_chosen?: string | null
          school_read?: string | null
          staff_reason?: string | null
          status?: string
          studio_id?: string
          verified_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "student_checks_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_checks_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_brand_kits: {
        Row: {
          created_at: string
          created_by: string | null
          id: string
          is_current: boolean
          source: string
          spec: Json
          studio_id: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: string
          is_current?: boolean
          source: string
          spec: Json
          studio_id: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: string
          is_current?: boolean
          source?: string
          spec?: Json
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "studio_brand_kits_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_brand_kits_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_closures: {
        Row: {
          created_at: string
          created_by: string | null
          ends_at_time: string | null
          ends_on: string
          id: string
          message: string | null
          notice_sent_at: string | null
          pays_instructors: boolean
          reason: string
          resumes_on: string | null
          starts_at_time: string | null
          starts_on: string
          studio_id: string
          subject: string | null
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          ends_at_time?: string | null
          ends_on: string
          id?: string
          message?: string | null
          notice_sent_at?: string | null
          pays_instructors?: boolean
          reason: string
          resumes_on?: string | null
          starts_at_time?: string | null
          starts_on: string
          studio_id: string
          subject?: string | null
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          ends_at_time?: string | null
          ends_on?: string
          id?: string
          message?: string | null
          notice_sent_at?: string | null
          pays_instructors?: boolean
          reason?: string
          resumes_on?: string | null
          starts_at_time?: string | null
          starts_on?: string
          studio_id?: string
          subject?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "studio_closures_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_closures_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_closures_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_invites: {
        Row: {
          accepted_at: string | null
          accepted_by: string | null
          created_at: string
          created_by: string | null
          email: string
          expires_at: string
          id: string
          instructor_id: string | null
          invited_name: string | null
          role: Database["public"]["Enums"]["staff_role"]
          studio_id: string
          token_hash: string
        }
        Insert: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          created_by?: string | null
          email: string
          expires_at: string
          id?: string
          instructor_id?: string | null
          invited_name?: string | null
          role?: Database["public"]["Enums"]["staff_role"]
          studio_id: string
          token_hash: string
        }
        Update: {
          accepted_at?: string | null
          accepted_by?: string | null
          created_at?: string
          created_by?: string | null
          email?: string
          expires_at?: string
          id?: string
          instructor_id?: string | null
          invited_name?: string | null
          role?: Database["public"]["Enums"]["staff_role"]
          studio_id?: string
          token_hash?: string
        }
        Relationships: [
          {
            foreignKeyName: "studio_invites_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_invites_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_payment_providers: {
        Row: {
          callback_token_ciphertext: string
          callback_token_sha256: string
          connected_at: string
          connected_by: string | null
          key_last4: string | null
          last_verified_at: string | null
          provider: Database["public"]["Enums"]["payment_provider"]
          secret_key_ciphertext: string
          studio_id: string
          test_mode: boolean
          updated_at: string
        }
        Insert: {
          callback_token_ciphertext: string
          callback_token_sha256: string
          connected_at?: string
          connected_by?: string | null
          key_last4?: string | null
          last_verified_at?: string | null
          provider: Database["public"]["Enums"]["payment_provider"]
          secret_key_ciphertext: string
          studio_id: string
          test_mode?: boolean
          updated_at?: string
        }
        Update: {
          callback_token_ciphertext?: string
          callback_token_sha256?: string
          connected_at?: string
          connected_by?: string | null
          key_last4?: string | null
          last_verified_at?: string | null
          provider?: Database["public"]["Enums"]["payment_provider"]
          secret_key_ciphertext?: string
          studio_id?: string
          test_mode?: boolean
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "studio_payment_providers_connected_by_fkey"
            columns: ["connected_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_payment_providers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_payment_providers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_settings: {
        Row: {
          adjacency_minutes: number
          ai_drafts_enabled: boolean
          assign_requires_availability: boolean
          assignment_confirmations: boolean
          auto_assign_open_classes: boolean
          auto_renew_enabled: boolean
          auto_renew_enabled_at: string | null
          availability_due_day: number
          availability_reminders_enabled: boolean
          bestie_enabled: boolean
          bestie_ends_on: string | null
          bestie_first_enabled_at: string | null
          bestie_headsup_hour: number | null
          bestie_price_group_cents: number
          bestie_price_pair_cents: number
          bestie_schools: string[] | null
          bestie_starts_on: string | null
          bestie_verify_until: string | null
          booking_cutoff_minutes: number
          booking_window_days: number
          brand_kit_runs_month: number
          brand_kit_runs_reset_on: string | null
          cancellation_cutoff_minutes: number
          carry_forward_enabled: boolean
          challenges_enabled: boolean
          checkin_closes_minutes_after: number
          checkin_opens_minutes_before: number
          checkin_secret: string
          checkin_window_enforced: boolean
          claiming_enabled: boolean
          close_time: string | null
          commitment_shortfall_weeks: number
          conversion_attribution: string
          conversion_bonus_cents: number
          conversion_bonus_enabled: boolean
          conversion_window_days: number
          convert_book_first_daily_cap: number
          convert_sequence_enabled: boolean
          core_claim_default_cap: number
          core_cutoff_hours: number
          core_min_bookings: number
          core_unmet_pay_cents: number | null
          core_unmet_pay_pct: number | null
          cover_auto_accept_enabled: boolean
          cover_escalation_hours: number
          created_at: string
          creator_upsell_plan_id: string | null
          daily_check_enabled: boolean
          desk_pay_mode: string
          disabled_templates: string[]
          dropin_payment_window_minutes: number
          finalise_attendance: boolean
          finalise_days_after: number
          first_class_offer_amount_cents: number | null
          first_class_offer_enabled: boolean
          first_class_offer_hours: number
          first_class_offer_kind: string
          first_class_offer_pct: number
          first_class_offer_plan_ids: string[] | null
          flex_deadline_hours: number
          flex_deadline_mode: string
          flex_deadline_time: string
          flex_enabled: boolean
          flex_min_bookings: number
          flex_nudge_enabled: boolean | null
          flex_nudge_hour: number | null
          flex_rescue_hours_before: number
          flex_standby_pay_cents: number
          flex_unmet_pay_cents: number
          free_first_class_enabled: boolean
          free_first_confirm_at: number | null
          free_first_core_only: boolean
          free_first_peak_allowed: boolean
          free_first_reservation_fee_cents: number
          free_first_reservation_from: string | null
          free_first_seats_per_class: number | null
          gift_apple_pay_verified: boolean
          gift_card_image_path: string | null
          gift_enabled: boolean
          gift_min_cents: number
          gift_presets: number[]
          guarantees_enabled: boolean
          guest_invites_members_only: boolean
          guest_passes_enabled: boolean
          hide_unstaffed_from_members: boolean
          how_to_buy: string | null
          instructor_booking_alerts: boolean
          instructor_class_reminders: boolean
          intro_offer_days: number
          intro_offer_exclusive: boolean
          intro_offer_plan_id: string | null
          invoice_address: string | null
          invoice_atp_date: string | null
          invoice_atp_no: string | null
          invoice_email: string | null
          invoice_landline: string | null
          invoice_mobile: string | null
          invoice_next_no: number
          invoice_proprietor: string | null
          invoice_registered_name: string | null
          invoice_series: string | null
          invoice_tin: string | null
          invoice_vat_rate: number
          keep_sequence_enabled: boolean
          late_cancel_consumes_credit: boolean
          late_cancel_fee_cents: number
          late_flex_cutoff_minutes: number
          max_bookings_per_day: number | null
          max_future_bookings: number | null
          max_unpaid_bookings: number | null
          messages_enabled: boolean
          morning_brief_send_at: string
          no_show_consumes_credit: boolean
          no_show_fee_cents: number
          occurrence_horizon_days: number
          onboarding_completed_at: string | null
          open_time: string | null
          opened_on: string | null
          pay_period_anchor: string | null
          pay_period_days: number
          pay_period_mode: string
          pay_period_second_day: number
          pay_settle_dow: number | null
          pay_settle_offset_days: number | null
          payee_notice_name: string | null
          payment_grace_days: number
          peak_allowance_enabled: boolean
          peak_cutoff_reminder_minutes: number
          post_edit_runs_month: number
          post_edit_runs_reset_on: string | null
          post_footer_line: string
          post_hashtags: string | null
          post_style: string
          private_buffer_minutes: number
          private_lead_time_hours: number
          private_replace_core_hours: number
          private_sessions_enabled: boolean
          public_instructor_name: string
          publication_enabled: boolean
          reminder_hours_before: number
          require_waiver: boolean
          retention_tasks_enabled: boolean
          retention_tasks_to: string
          roster_confirm_days: number
          seat_caps_enabled: boolean
          setup_optional_items: string[]
          setup_progress: Json
          significant_move_hours: number
          studio_id: string
          studio_voice: string | null
          sub_late_free_cancel: boolean
          suspension_at: number
          suspension_days: number
          suspension_enabled: boolean
          suspension_repeat_days: number
          suspension_warn_at: number
          suspension_window_days: number
          time_format: string
          unstaffed_deadline_hours: number
          updated_at: string
          waitlist_cutoff_minutes: number
          waitlist_enabled: boolean
          waitlist_offer_window_minutes: number
          waiver_text: string | null
          website_chat_enabled: boolean
          week_confirm_ask_dow: number
          week_confirm_enabled: boolean
          week_confirm_escalate_days: number
          week_confirm_escalate_dow: number
          week_confirm_remind_dow: number
          week_starts_on: number
          weekly_campaigns_enabled: boolean
        }
        Insert: {
          adjacency_minutes?: number
          ai_drafts_enabled?: boolean
          assign_requires_availability?: boolean
          assignment_confirmations?: boolean
          auto_assign_open_classes?: boolean
          auto_renew_enabled?: boolean
          auto_renew_enabled_at?: string | null
          availability_due_day?: number
          availability_reminders_enabled?: boolean
          bestie_enabled?: boolean
          bestie_ends_on?: string | null
          bestie_first_enabled_at?: string | null
          bestie_headsup_hour?: number | null
          bestie_price_group_cents?: number
          bestie_price_pair_cents?: number
          bestie_schools?: string[] | null
          bestie_starts_on?: string | null
          bestie_verify_until?: string | null
          booking_cutoff_minutes?: number
          booking_window_days?: number
          brand_kit_runs_month?: number
          brand_kit_runs_reset_on?: string | null
          cancellation_cutoff_minutes?: number
          carry_forward_enabled?: boolean
          challenges_enabled?: boolean
          checkin_closes_minutes_after?: number
          checkin_opens_minutes_before?: number
          checkin_secret?: string
          checkin_window_enforced?: boolean
          claiming_enabled?: boolean
          close_time?: string | null
          commitment_shortfall_weeks?: number
          conversion_attribution?: string
          conversion_bonus_cents?: number
          conversion_bonus_enabled?: boolean
          conversion_window_days?: number
          convert_book_first_daily_cap?: number
          convert_sequence_enabled?: boolean
          core_claim_default_cap?: number
          core_cutoff_hours?: number
          core_min_bookings?: number
          core_unmet_pay_cents?: number | null
          core_unmet_pay_pct?: number | null
          cover_auto_accept_enabled?: boolean
          cover_escalation_hours?: number
          created_at?: string
          creator_upsell_plan_id?: string | null
          daily_check_enabled?: boolean
          desk_pay_mode?: string
          disabled_templates?: string[]
          dropin_payment_window_minutes?: number
          finalise_attendance?: boolean
          finalise_days_after?: number
          first_class_offer_amount_cents?: number | null
          first_class_offer_enabled?: boolean
          first_class_offer_hours?: number
          first_class_offer_kind?: string
          first_class_offer_pct?: number
          first_class_offer_plan_ids?: string[] | null
          flex_deadline_hours?: number
          flex_deadline_mode?: string
          flex_deadline_time?: string
          flex_enabled?: boolean
          flex_min_bookings?: number
          flex_nudge_enabled?: boolean | null
          flex_nudge_hour?: number | null
          flex_rescue_hours_before?: number
          flex_standby_pay_cents?: number
          flex_unmet_pay_cents?: number
          free_first_class_enabled?: boolean
          free_first_confirm_at?: number | null
          free_first_core_only?: boolean
          free_first_peak_allowed?: boolean
          free_first_reservation_fee_cents?: number
          free_first_reservation_from?: string | null
          free_first_seats_per_class?: number | null
          gift_apple_pay_verified?: boolean
          gift_card_image_path?: string | null
          gift_enabled?: boolean
          gift_min_cents?: number
          gift_presets?: number[]
          guarantees_enabled?: boolean
          guest_invites_members_only?: boolean
          guest_passes_enabled?: boolean
          hide_unstaffed_from_members?: boolean
          how_to_buy?: string | null
          instructor_booking_alerts?: boolean
          instructor_class_reminders?: boolean
          intro_offer_days?: number
          intro_offer_exclusive?: boolean
          intro_offer_plan_id?: string | null
          invoice_address?: string | null
          invoice_atp_date?: string | null
          invoice_atp_no?: string | null
          invoice_email?: string | null
          invoice_landline?: string | null
          invoice_mobile?: string | null
          invoice_next_no?: number
          invoice_proprietor?: string | null
          invoice_registered_name?: string | null
          invoice_series?: string | null
          invoice_tin?: string | null
          invoice_vat_rate?: number
          keep_sequence_enabled?: boolean
          late_cancel_consumes_credit?: boolean
          late_cancel_fee_cents?: number
          late_flex_cutoff_minutes?: number
          max_bookings_per_day?: number | null
          max_future_bookings?: number | null
          max_unpaid_bookings?: number | null
          messages_enabled?: boolean
          morning_brief_send_at?: string
          no_show_consumes_credit?: boolean
          no_show_fee_cents?: number
          occurrence_horizon_days?: number
          onboarding_completed_at?: string | null
          open_time?: string | null
          opened_on?: string | null
          pay_period_anchor?: string | null
          pay_period_days?: number
          pay_period_mode?: string
          pay_period_second_day?: number
          pay_settle_dow?: number | null
          pay_settle_offset_days?: number | null
          payee_notice_name?: string | null
          payment_grace_days?: number
          peak_allowance_enabled?: boolean
          peak_cutoff_reminder_minutes?: number
          post_edit_runs_month?: number
          post_edit_runs_reset_on?: string | null
          post_footer_line?: string
          post_hashtags?: string | null
          post_style?: string
          private_buffer_minutes?: number
          private_lead_time_hours?: number
          private_replace_core_hours?: number
          private_sessions_enabled?: boolean
          public_instructor_name?: string
          publication_enabled?: boolean
          reminder_hours_before?: number
          require_waiver?: boolean
          retention_tasks_enabled?: boolean
          retention_tasks_to?: string
          roster_confirm_days?: number
          seat_caps_enabled?: boolean
          setup_optional_items?: string[]
          setup_progress?: Json
          significant_move_hours?: number
          studio_id: string
          studio_voice?: string | null
          sub_late_free_cancel?: boolean
          suspension_at?: number
          suspension_days?: number
          suspension_enabled?: boolean
          suspension_repeat_days?: number
          suspension_warn_at?: number
          suspension_window_days?: number
          time_format?: string
          unstaffed_deadline_hours?: number
          updated_at?: string
          waitlist_cutoff_minutes?: number
          waitlist_enabled?: boolean
          waitlist_offer_window_minutes?: number
          waiver_text?: string | null
          website_chat_enabled?: boolean
          week_confirm_ask_dow?: number
          week_confirm_enabled?: boolean
          week_confirm_escalate_days?: number
          week_confirm_escalate_dow?: number
          week_confirm_remind_dow?: number
          week_starts_on?: number
          weekly_campaigns_enabled?: boolean
        }
        Update: {
          adjacency_minutes?: number
          ai_drafts_enabled?: boolean
          assign_requires_availability?: boolean
          assignment_confirmations?: boolean
          auto_assign_open_classes?: boolean
          auto_renew_enabled?: boolean
          auto_renew_enabled_at?: string | null
          availability_due_day?: number
          availability_reminders_enabled?: boolean
          bestie_enabled?: boolean
          bestie_ends_on?: string | null
          bestie_first_enabled_at?: string | null
          bestie_headsup_hour?: number | null
          bestie_price_group_cents?: number
          bestie_price_pair_cents?: number
          bestie_schools?: string[] | null
          bestie_starts_on?: string | null
          bestie_verify_until?: string | null
          booking_cutoff_minutes?: number
          booking_window_days?: number
          brand_kit_runs_month?: number
          brand_kit_runs_reset_on?: string | null
          cancellation_cutoff_minutes?: number
          carry_forward_enabled?: boolean
          challenges_enabled?: boolean
          checkin_closes_minutes_after?: number
          checkin_opens_minutes_before?: number
          checkin_secret?: string
          checkin_window_enforced?: boolean
          claiming_enabled?: boolean
          close_time?: string | null
          commitment_shortfall_weeks?: number
          conversion_attribution?: string
          conversion_bonus_cents?: number
          conversion_bonus_enabled?: boolean
          conversion_window_days?: number
          convert_book_first_daily_cap?: number
          convert_sequence_enabled?: boolean
          core_claim_default_cap?: number
          core_cutoff_hours?: number
          core_min_bookings?: number
          core_unmet_pay_cents?: number | null
          core_unmet_pay_pct?: number | null
          cover_auto_accept_enabled?: boolean
          cover_escalation_hours?: number
          created_at?: string
          creator_upsell_plan_id?: string | null
          daily_check_enabled?: boolean
          desk_pay_mode?: string
          disabled_templates?: string[]
          dropin_payment_window_minutes?: number
          finalise_attendance?: boolean
          finalise_days_after?: number
          first_class_offer_amount_cents?: number | null
          first_class_offer_enabled?: boolean
          first_class_offer_hours?: number
          first_class_offer_kind?: string
          first_class_offer_pct?: number
          first_class_offer_plan_ids?: string[] | null
          flex_deadline_hours?: number
          flex_deadline_mode?: string
          flex_deadline_time?: string
          flex_enabled?: boolean
          flex_min_bookings?: number
          flex_nudge_enabled?: boolean | null
          flex_nudge_hour?: number | null
          flex_rescue_hours_before?: number
          flex_standby_pay_cents?: number
          flex_unmet_pay_cents?: number
          free_first_class_enabled?: boolean
          free_first_confirm_at?: number | null
          free_first_core_only?: boolean
          free_first_peak_allowed?: boolean
          free_first_reservation_fee_cents?: number
          free_first_reservation_from?: string | null
          free_first_seats_per_class?: number | null
          gift_apple_pay_verified?: boolean
          gift_card_image_path?: string | null
          gift_enabled?: boolean
          gift_min_cents?: number
          gift_presets?: number[]
          guarantees_enabled?: boolean
          guest_invites_members_only?: boolean
          guest_passes_enabled?: boolean
          hide_unstaffed_from_members?: boolean
          how_to_buy?: string | null
          instructor_booking_alerts?: boolean
          instructor_class_reminders?: boolean
          intro_offer_days?: number
          intro_offer_exclusive?: boolean
          intro_offer_plan_id?: string | null
          invoice_address?: string | null
          invoice_atp_date?: string | null
          invoice_atp_no?: string | null
          invoice_email?: string | null
          invoice_landline?: string | null
          invoice_mobile?: string | null
          invoice_next_no?: number
          invoice_proprietor?: string | null
          invoice_registered_name?: string | null
          invoice_series?: string | null
          invoice_tin?: string | null
          invoice_vat_rate?: number
          keep_sequence_enabled?: boolean
          late_cancel_consumes_credit?: boolean
          late_cancel_fee_cents?: number
          late_flex_cutoff_minutes?: number
          max_bookings_per_day?: number | null
          max_future_bookings?: number | null
          max_unpaid_bookings?: number | null
          messages_enabled?: boolean
          morning_brief_send_at?: string
          no_show_consumes_credit?: boolean
          no_show_fee_cents?: number
          occurrence_horizon_days?: number
          onboarding_completed_at?: string | null
          open_time?: string | null
          opened_on?: string | null
          pay_period_anchor?: string | null
          pay_period_days?: number
          pay_period_mode?: string
          pay_period_second_day?: number
          pay_settle_dow?: number | null
          pay_settle_offset_days?: number | null
          payee_notice_name?: string | null
          payment_grace_days?: number
          peak_allowance_enabled?: boolean
          peak_cutoff_reminder_minutes?: number
          post_edit_runs_month?: number
          post_edit_runs_reset_on?: string | null
          post_footer_line?: string
          post_hashtags?: string | null
          post_style?: string
          private_buffer_minutes?: number
          private_lead_time_hours?: number
          private_replace_core_hours?: number
          private_sessions_enabled?: boolean
          public_instructor_name?: string
          publication_enabled?: boolean
          reminder_hours_before?: number
          require_waiver?: boolean
          retention_tasks_enabled?: boolean
          retention_tasks_to?: string
          roster_confirm_days?: number
          seat_caps_enabled?: boolean
          setup_optional_items?: string[]
          setup_progress?: Json
          significant_move_hours?: number
          studio_id?: string
          studio_voice?: string | null
          sub_late_free_cancel?: boolean
          suspension_at?: number
          suspension_days?: number
          suspension_enabled?: boolean
          suspension_repeat_days?: number
          suspension_warn_at?: number
          suspension_window_days?: number
          time_format?: string
          unstaffed_deadline_hours?: number
          updated_at?: string
          waitlist_cutoff_minutes?: number
          waitlist_enabled?: boolean
          waitlist_offer_window_minutes?: number
          waiver_text?: string | null
          website_chat_enabled?: boolean
          week_confirm_ask_dow?: number
          week_confirm_enabled?: boolean
          week_confirm_escalate_days?: number
          week_confirm_escalate_dow?: number
          week_confirm_remind_dow?: number
          week_starts_on?: number
          weekly_campaigns_enabled?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "studio_settings_creator_upsell_plan_id_fkey"
            columns: ["creator_upsell_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_settings_intro_offer_plan_id_fkey"
            columns: ["intro_offer_plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_settings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_settings_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_staff: {
        Row: {
          created_at: string
          email: string
          id: string
          invited_at: string | null
          joined_at: string | null
          removed_at: string | null
          role: Database["public"]["Enums"]["staff_role"]
          status: string
          studio_id: string
          updated_at: string
          user_id: string | null
        }
        Insert: {
          created_at?: string
          email: string
          id?: string
          invited_at?: string | null
          joined_at?: string | null
          removed_at?: string | null
          role: Database["public"]["Enums"]["staff_role"]
          status?: string
          studio_id: string
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          created_at?: string
          email?: string
          id?: string
          invited_at?: string | null
          joined_at?: string | null
          removed_at?: string | null
          role?: Database["public"]["Enums"]["staff_role"]
          status?: string
          studio_id?: string
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "studio_staff_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_staff_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "studio_staff_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      studios: {
        Row: {
          accent_color: string | null
          android_package: string | null
          android_sha256_fingerprints: string | null
          app_banner_name: string | null
          app_store_url: string | null
          archived_at: string | null
          brand_color: string | null
          checkin_slug: string | null
          contact_email: string | null
          contact_phone: string | null
          country: string | null
          created_at: string
          currency: string
          custom_domain: string | null
          google_play_url: string | null
          id: string
          instagram_handle: string | null
          install_welcome: string | null
          ios_bundle_id: string | null
          ios_team_id: string | null
          login_image_focus_x: number
          login_image_focus_y: number
          login_image_url: string | null
          login_tagline: string | null
          logo_url: string | null
          name: string
          slug: string
          status: string
          stripe_account_id: string | null
          theme_preset: Database["public"]["Enums"]["theme_preset"]
          timezone: string
          updated_at: string
        }
        Insert: {
          accent_color?: string | null
          android_package?: string | null
          android_sha256_fingerprints?: string | null
          app_banner_name?: string | null
          app_store_url?: string | null
          archived_at?: string | null
          brand_color?: string | null
          checkin_slug?: string | null
          contact_email?: string | null
          contact_phone?: string | null
          country?: string | null
          created_at?: string
          currency: string
          custom_domain?: string | null
          google_play_url?: string | null
          id?: string
          instagram_handle?: string | null
          install_welcome?: string | null
          ios_bundle_id?: string | null
          ios_team_id?: string | null
          login_image_focus_x?: number
          login_image_focus_y?: number
          login_image_url?: string | null
          login_tagline?: string | null
          logo_url?: string | null
          name: string
          slug: string
          status?: string
          stripe_account_id?: string | null
          theme_preset?: Database["public"]["Enums"]["theme_preset"]
          timezone: string
          updated_at?: string
        }
        Update: {
          accent_color?: string | null
          android_package?: string | null
          android_sha256_fingerprints?: string | null
          app_banner_name?: string | null
          app_store_url?: string | null
          archived_at?: string | null
          brand_color?: string | null
          checkin_slug?: string | null
          contact_email?: string | null
          contact_phone?: string | null
          country?: string | null
          created_at?: string
          currency?: string
          custom_domain?: string | null
          google_play_url?: string | null
          id?: string
          instagram_handle?: string | null
          install_welcome?: string | null
          ios_bundle_id?: string | null
          ios_team_id?: string | null
          login_image_focus_x?: number
          login_image_focus_y?: number
          login_image_url?: string | null
          login_tagline?: string | null
          logo_url?: string | null
          name?: string
          slug?: string
          status?: string
          stripe_account_id?: string | null
          theme_preset?: Database["public"]["Enums"]["theme_preset"]
          timezone?: string
          updated_at?: string
        }
        Relationships: []
      }
      thread_messages: {
        Row: {
          attachment_bytes: number | null
          attachment_mime: string | null
          attachment_name: string | null
          attachment_path: string | null
          body: string
          created_at: string
          given_email: string | null
          given_name: string | null
          given_phone: string | null
          id: string
          page_url: string | null
          sender_kind: Database["public"]["Enums"]["message_sender_kind"]
          sender_user_id: string | null
          source: string
          studio_id: string
          thread_id: string
        }
        Insert: {
          attachment_bytes?: number | null
          attachment_mime?: string | null
          attachment_name?: string | null
          attachment_path?: string | null
          body: string
          created_at?: string
          given_email?: string | null
          given_name?: string | null
          given_phone?: string | null
          id?: string
          page_url?: string | null
          sender_kind: Database["public"]["Enums"]["message_sender_kind"]
          sender_user_id?: string | null
          source?: string
          studio_id: string
          thread_id: string
        }
        Update: {
          attachment_bytes?: number | null
          attachment_mime?: string | null
          attachment_name?: string | null
          attachment_path?: string | null
          body?: string
          created_at?: string
          given_email?: string | null
          given_name?: string | null
          given_phone?: string | null
          id?: string
          page_url?: string | null
          sender_kind?: Database["public"]["Enums"]["message_sender_kind"]
          sender_user_id?: string | null
          source?: string
          studio_id?: string
          thread_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "thread_messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "thread_messages_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "thread_messages_thread_id_fkey"
            columns: ["thread_id"]
            isOneToOne: false
            referencedRelation: "message_threads"
            referencedColumns: ["id"]
          },
        ]
      }
      timeline_events: {
        Row: {
          actor_user_id: string | null
          created_at: string
          description: string | null
          id: string
          member_id: string
          metadata: Json
          occurred_at: string
          ref_id: string | null
          ref_table: string | null
          studio_id: string
          title: string
          type: string
        }
        Insert: {
          actor_user_id?: string | null
          created_at?: string
          description?: string | null
          id?: string
          member_id: string
          metadata?: Json
          occurred_at: string
          ref_id?: string | null
          ref_table?: string | null
          studio_id: string
          title: string
          type: string
        }
        Update: {
          actor_user_id?: string | null
          created_at?: string
          description?: string | null
          id?: string
          member_id?: string
          metadata?: Json
          occurred_at?: string
          ref_id?: string | null
          ref_table?: string | null
          studio_id?: string
          title?: string
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "timeline_events_actor_user_id_fkey"
            columns: ["actor_user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "timeline_events_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "timeline_events_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "timeline_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "timeline_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      waitlist_offers: {
        Row: {
          booking_id: string
          created_at: string
          expires_at: string
          id: string
          occurrence_id: string
          offered_at: string
          outcome: string | null
          responded_at: string | null
          studio_id: string
        }
        Insert: {
          booking_id: string
          created_at?: string
          expires_at: string
          id?: string
          occurrence_id: string
          offered_at?: string
          outcome?: string | null
          responded_at?: string | null
          studio_id: string
        }
        Update: {
          booking_id?: string
          created_at?: string
          expires_at?: string
          id?: string
          occurrence_id?: string
          offered_at?: string
          outcome?: string | null
          responded_at?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "waitlist_offers_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waitlist_offers_occurrence_id_fkey"
            columns: ["occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waitlist_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waitlist_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      waiver_signatures: {
        Row: {
          content_hash: string
          created_at: string
          document_id: string | null
          id: string
          ip: unknown
          member_id: string
          method: string
          signature_path: string | null
          signed_at: string
          signed_name: string
          studio_id: string
          user_agent: string | null
          user_id: string | null
          version_id: string
        }
        Insert: {
          content_hash: string
          created_at?: string
          document_id?: string | null
          id?: string
          ip?: unknown
          member_id: string
          method?: string
          signature_path?: string | null
          signed_at?: string
          signed_name: string
          studio_id: string
          user_agent?: string | null
          user_id?: string | null
          version_id: string
        }
        Update: {
          content_hash?: string
          created_at?: string
          document_id?: string | null
          id?: string
          ip?: unknown
          member_id?: string
          method?: string
          signature_path?: string | null
          signed_at?: string
          signed_name?: string
          studio_id?: string
          user_agent?: string | null
          user_id?: string | null
          version_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "waiver_signatures_document_id_fkey"
            columns: ["document_id"]
            isOneToOne: false
            referencedRelation: "member_documents"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_signatures_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_signatures_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_signatures_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_signatures_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_signatures_version_id_fkey"
            columns: ["version_id"]
            isOneToOne: false
            referencedRelation: "waiver_versions"
            referencedColumns: ["id"]
          },
        ]
      }
      waiver_versions: {
        Row: {
          body: string | null
          content_hash: string
          created_at: string
          created_by: string | null
          format: string
          id: string
          requires_resign: boolean
          storage_path: string | null
          studio_id: string
        }
        Insert: {
          body?: string | null
          content_hash: string
          created_at?: string
          created_by?: string | null
          format: string
          id?: string
          requires_resign?: boolean
          storage_path?: string | null
          studio_id: string
        }
        Update: {
          body?: string | null
          content_hash?: string
          created_at?: string
          created_by?: string | null
          format?: string
          id?: string
          requires_resign?: boolean
          storage_path?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "waiver_versions_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_versions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "waiver_versions_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      website_chat_checks: {
        Row: {
          at: string
          email: string | null
          id: number
          ip_hash: string | null
          studio_id: string
        }
        Insert: {
          at?: string
          email?: string | null
          id?: number
          ip_hash?: string | null
          studio_id: string
        }
        Update: {
          at?: string
          email?: string | null
          id?: number
          ip_hash?: string | null
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "website_chat_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "website_chat_checks_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_coach_goals: {
        Row: {
          created_at: string
          id: string
          instructor_id: string
          kind: string
          season_id: string
          studio_id: string
          target: number
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          instructor_id: string
          kind: string
          season_id: string
          studio_id: string
          target: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          instructor_id?: string
          kind?: string
          season_id?: string
          studio_id?: string
          target?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_coach_goals_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_goals_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "wrapped_seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_goals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_goals_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_coach_sends: {
        Row: {
          attempt: number
          channel: string
          dedupe_key: string
          id: string
          instructor_id: string
          notification_id: string | null
          queued_at: string
          season_id: string
          state: string
          studio_id: string
        }
        Insert: {
          attempt?: number
          channel: string
          dedupe_key: string
          id?: string
          instructor_id: string
          notification_id?: string | null
          queued_at?: string
          season_id: string
          state?: string
          studio_id: string
        }
        Update: {
          attempt?: number
          channel?: string
          dedupe_key?: string
          id?: string
          instructor_id?: string
          notification_id?: string | null
          queued_at?: string
          season_id?: string
          state?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_coach_sends_instructor_id_fkey"
            columns: ["instructor_id"]
            isOneToOne: false
            referencedRelation: "instructors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_sends_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_sends_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "wrapped_seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_coach_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_fonts: {
        Row: {
          italic_path: string | null
          licence_confirmed_at: string | null
          licence_confirmed_by: string | null
          regular_path: string | null
          studio_id: string
          updated_at: string
        }
        Insert: {
          italic_path?: string | null
          licence_confirmed_at?: string | null
          licence_confirmed_by?: string | null
          regular_path?: string | null
          studio_id: string
          updated_at?: string
        }
        Update: {
          italic_path?: string | null
          licence_confirmed_at?: string | null
          licence_confirmed_by?: string | null
          regular_path?: string | null
          studio_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_fonts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_fonts_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: true
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_offers: {
        Row: {
          batch_id: string
          code_id: string
          created_at: string
          expires_at: string
          id: string
          member_id: string
          offer_line: string
          opened_at: string
          pct: number
          plan_ids: string[]
          season_id: string
          studio_id: string
          used_at: string | null
        }
        Insert: {
          batch_id: string
          code_id: string
          created_at?: string
          expires_at: string
          id?: string
          member_id: string
          offer_line: string
          opened_at: string
          pct: number
          plan_ids?: string[]
          season_id: string
          studio_id: string
          used_at?: string | null
        }
        Update: {
          batch_id?: string
          code_id?: string
          created_at?: string
          expires_at?: string
          id?: string
          member_id?: string
          offer_line?: string
          opened_at?: string
          pct?: number
          plan_ids?: string[]
          season_id?: string
          studio_id?: string
          used_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_offers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "discount_code_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_code_id_fkey"
            columns: ["code_id"]
            isOneToOne: false
            referencedRelation: "discount_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "wrapped_seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_offers_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_seasons: {
        Row: {
          badge_plan_ids: string[] | null
          coach_email_banner_url: string | null
          coach_paused_at: string | null
          coach_published_at: string | null
          coach_published_by: string | null
          created_at: string
          created_by: string | null
          email_banner_url: string | null
          ends_on: string
          goal_plan_1: string | null
          goal_plan_2: string | null
          goal_plan_3: string | null
          id: string
          name: string
          offer_hours: number | null
          offer_pct: number | null
          offer_plan_ids: string[] | null
          paused_at: string | null
          published_at: string | null
          published_by: string | null
          shown_until: string | null
          starts_on: string
          status: string
          studio_id: string
          thanks_body: string | null
          thanks_from: string | null
          updated_at: string
        }
        Insert: {
          badge_plan_ids?: string[] | null
          coach_email_banner_url?: string | null
          coach_paused_at?: string | null
          coach_published_at?: string | null
          coach_published_by?: string | null
          created_at?: string
          created_by?: string | null
          email_banner_url?: string | null
          ends_on: string
          goal_plan_1?: string | null
          goal_plan_2?: string | null
          goal_plan_3?: string | null
          id?: string
          name: string
          offer_hours?: number | null
          offer_pct?: number | null
          offer_plan_ids?: string[] | null
          paused_at?: string | null
          published_at?: string | null
          published_by?: string | null
          shown_until?: string | null
          starts_on: string
          status?: string
          studio_id: string
          thanks_body?: string | null
          thanks_from?: string | null
          updated_at?: string
        }
        Update: {
          badge_plan_ids?: string[] | null
          coach_email_banner_url?: string | null
          coach_paused_at?: string | null
          coach_published_at?: string | null
          coach_published_by?: string | null
          created_at?: string
          created_by?: string | null
          email_banner_url?: string | null
          ends_on?: string
          goal_plan_1?: string | null
          goal_plan_2?: string | null
          goal_plan_3?: string | null
          id?: string
          name?: string
          offer_hours?: number | null
          offer_pct?: number | null
          offer_plan_ids?: string[] | null
          paused_at?: string | null
          published_at?: string | null
          published_by?: string | null
          shown_until?: string | null
          starts_on?: string
          status?: string
          studio_id?: string
          thanks_body?: string | null
          thanks_from?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_seasons_goal_plan_1_fkey"
            columns: ["goal_plan_1"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_seasons_goal_plan_2_fkey"
            columns: ["goal_plan_2"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_seasons_goal_plan_3_fkey"
            columns: ["goal_plan_3"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_seasons_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_seasons_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      wrapped_sends: {
        Row: {
          attempt: number
          channel: string
          dedupe_key: string
          id: string
          member_id: string
          notification_id: string | null
          queued_at: string
          season_id: string
          state: string
          studio_id: string
        }
        Insert: {
          attempt?: number
          channel: string
          dedupe_key: string
          id?: string
          member_id: string
          notification_id?: string | null
          queued_at?: string
          season_id: string
          state?: string
          studio_id: string
        }
        Update: {
          attempt?: number
          channel?: string
          dedupe_key?: string
          id?: string
          member_id?: string
          notification_id?: string | null
          queued_at?: string
          season_id?: string
          state?: string
          studio_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "wrapped_sends_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_sends_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_sends_notification_id_fkey"
            columns: ["notification_id"]
            isOneToOne: false
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_sends_season_id_fkey"
            columns: ["season_id"]
            isOneToOne: false
            referencedRelation: "wrapped_seasons"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "wrapped_sends_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      xendit_events: {
        Row: {
          error: string | null
          event_id: string
          event_type: string | null
          id: string
          payload: Json
          processed_at: string | null
          purchase_id: string | null
          received_at: string
          result: string | null
          studio_id: string | null
        }
        Insert: {
          error?: string | null
          event_id: string
          event_type?: string | null
          id?: string
          payload: Json
          processed_at?: string | null
          purchase_id?: string | null
          received_at?: string
          result?: string | null
          studio_id?: string | null
        }
        Update: {
          error?: string | null
          event_id?: string
          event_type?: string | null
          id?: string
          payload?: Json
          processed_at?: string | null
          purchase_id?: string | null
          received_at?: string
          result?: string | null
          studio_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "xendit_events_purchase_id_fkey"
            columns: ["purchase_id"]
            isOneToOne: false
            referencedRelation: "xendit_purchases"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_events_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      xendit_purchases: {
        Row: {
          amount_cents: number
          attempt: number | null
          auto_membership_id: string | null
          auto_period_end: string | null
          bestie_group_id: string | null
          booking_id: string | null
          buyer_email: string | null
          buyer_name: string | null
          buyer_phone: string | null
          claimed_at: string | null
          claimed_member_id: string | null
          completed_at: string | null
          created_at: string
          credit_applied_cents: number
          currency: string
          discount_cents: number | null
          discount_code_use_id: string | null
          failure_reason: string | null
          gift_card_id: string | null
          guest_payment_id: string | null
          guest_status: string | null
          hold_booking_id: string | null
          id: string
          kind: string
          last_return_check_at: string | null
          last_return_check_result: string | null
          list_price_cents: number | null
          member_id: string | null
          net_request_id: number | null
          payment_link_url: string | null
          payment_method_id: string | null
          payment_request_id: string | null
          payment_session_id: string | null
          plan_id: string | null
          private_occurrence_id: string | null
          product_order_id: string | null
          promotion_id: string | null
          renews_membership_id: string | null
          save_method: boolean
          status: string
          studio_id: string
          updated_at: string
          xendit_payment_id: string | null
        }
        Insert: {
          amount_cents: number
          attempt?: number | null
          auto_membership_id?: string | null
          auto_period_end?: string | null
          bestie_group_id?: string | null
          booking_id?: string | null
          buyer_email?: string | null
          buyer_name?: string | null
          buyer_phone?: string | null
          claimed_at?: string | null
          claimed_member_id?: string | null
          completed_at?: string | null
          created_at?: string
          credit_applied_cents?: number
          currency: string
          discount_cents?: number | null
          discount_code_use_id?: string | null
          failure_reason?: string | null
          gift_card_id?: string | null
          guest_payment_id?: string | null
          guest_status?: string | null
          hold_booking_id?: string | null
          id?: string
          kind?: string
          last_return_check_at?: string | null
          last_return_check_result?: string | null
          list_price_cents?: number | null
          member_id?: string | null
          net_request_id?: number | null
          payment_link_url?: string | null
          payment_method_id?: string | null
          payment_request_id?: string | null
          payment_session_id?: string | null
          plan_id?: string | null
          private_occurrence_id?: string | null
          product_order_id?: string | null
          promotion_id?: string | null
          renews_membership_id?: string | null
          save_method?: boolean
          status?: string
          studio_id: string
          updated_at?: string
          xendit_payment_id?: string | null
        }
        Update: {
          amount_cents?: number
          attempt?: number | null
          auto_membership_id?: string | null
          auto_period_end?: string | null
          bestie_group_id?: string | null
          booking_id?: string | null
          buyer_email?: string | null
          buyer_name?: string | null
          buyer_phone?: string | null
          claimed_at?: string | null
          claimed_member_id?: string | null
          completed_at?: string | null
          created_at?: string
          credit_applied_cents?: number
          currency?: string
          discount_cents?: number | null
          discount_code_use_id?: string | null
          failure_reason?: string | null
          gift_card_id?: string | null
          guest_payment_id?: string | null
          guest_status?: string | null
          hold_booking_id?: string | null
          id?: string
          kind?: string
          last_return_check_at?: string | null
          last_return_check_result?: string | null
          list_price_cents?: number | null
          member_id?: string | null
          net_request_id?: number | null
          payment_link_url?: string | null
          payment_method_id?: string | null
          payment_request_id?: string | null
          payment_session_id?: string | null
          plan_id?: string | null
          private_occurrence_id?: string | null
          product_order_id?: string | null
          promotion_id?: string | null
          renews_membership_id?: string | null
          save_method?: boolean
          status?: string
          studio_id?: string
          updated_at?: string
          xendit_payment_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "xendit_purchases_auto_membership_id_fkey"
            columns: ["auto_membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_bestie_group_id_fkey"
            columns: ["bestie_group_id"]
            isOneToOne: false
            referencedRelation: "bestie_groups"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_booking_id_fkey"
            columns: ["booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_claimed_member_id_fkey"
            columns: ["claimed_member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_claimed_member_id_fkey"
            columns: ["claimed_member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_discount_code_use_id_fkey"
            columns: ["discount_code_use_id"]
            isOneToOne: false
            referencedRelation: "discount_code_uses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_gift_card_id_fkey"
            columns: ["gift_card_id"]
            isOneToOne: false
            referencedRelation: "gift_cards"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_guest_payment_id_fkey"
            columns: ["guest_payment_id"]
            isOneToOne: false
            referencedRelation: "payments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_hold_booking_id_fkey"
            columns: ["hold_booking_id"]
            isOneToOne: false
            referencedRelation: "bookings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "member_quick_view"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_member_id_fkey"
            columns: ["member_id"]
            isOneToOne: false
            referencedRelation: "members"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_payment_method_id_fkey"
            columns: ["payment_method_id"]
            isOneToOne: false
            referencedRelation: "member_payment_methods"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "membership_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_private_occurrence_id_fkey"
            columns: ["private_occurrence_id"]
            isOneToOne: false
            referencedRelation: "class_occurrences"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_product_order_id_fkey"
            columns: ["product_order_id"]
            isOneToOne: false
            referencedRelation: "product_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_promotion_id_fkey"
            columns: ["promotion_id"]
            isOneToOne: false
            referencedRelation: "plan_promotions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_renews_membership_id_fkey"
            columns: ["renews_membership_id"]
            isOneToOne: false
            referencedRelation: "memberships"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "xendit_purchases_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      member_quick_view: {
        Row: {
          avatar_url: string | null
          current_streak: number | null
          date_of_birth: string | null
          first_name: string | null
          first_visit_at: string | null
          id: string | null
          joined_on: string | null
          last_name: string | null
          last_visit_at: string | null
          lifetime_visits: number | null
          status: Database["public"]["Enums"]["member_status"] | null
          studio_id: string | null
        }
        Insert: {
          avatar_url?: string | null
          current_streak?: number | null
          date_of_birth?: string | null
          first_name?: string | null
          first_visit_at?: string | null
          id?: string | null
          joined_on?: string | null
          last_name?: string | null
          last_visit_at?: string | null
          lifetime_visits?: number | null
          status?: Database["public"]["Enums"]["member_status"] | null
          studio_id?: string | null
        }
        Update: {
          avatar_url?: string | null
          current_streak?: number | null
          date_of_birth?: string | null
          first_name?: string | null
          first_visit_at?: string | null
          id?: string | null
          joined_on?: string | null
          last_name?: string | null
          last_visit_at?: string | null
          lifetime_visits?: number | null
          status?: Database["public"]["Enums"]["member_status"] | null
          studio_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "members_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studio_public"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "members_studio_id_fkey"
            columns: ["studio_id"]
            isOneToOne: false
            referencedRelation: "studios"
            referencedColumns: ["id"]
          },
        ]
      }
      studio_public: {
        Row: {
          brand_color: string | null
          country: string | null
          currency: string | null
          custom_domain: string | null
          id: string | null
          logo_url: string | null
          name: string | null
          slug: string | null
          status: string | null
          timezone: string | null
        }
        Insert: {
          brand_color?: string | null
          country?: string | null
          currency?: string | null
          custom_domain?: string | null
          id?: string | null
          logo_url?: string | null
          name?: string | null
          slug?: string | null
          status?: string | null
          timezone?: string | null
        }
        Update: {
          brand_color?: string | null
          country?: string | null
          currency?: string | null
          custom_domain?: string | null
          id?: string | null
          logo_url?: string | null
          name?: string | null
          slug?: string | null
          status?: string | null
          timezone?: string | null
        }
        Relationships: []
      }
    }
    Functions: {
      accept_cover: { Args: { p_occurrence_id: string }; Returns: Json }
      accept_studio_invite: {
        Args: { p_full_name: string; p_password: string; p_token: string }
        Returns: Database["public"]["CompositeTypes"]["invite_acceptance"]
        SetofOptions: {
          from: "*"
          to: "invite_acceptance"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      activate_purchase: {
        Args: {
          p_currency: string
          p_enforce_seat_cap?: boolean
          p_member_id: string
          p_plan_id: string
          p_price_cents: number
          p_stripe_customer?: string
          p_stripe_subscription?: string
          p_studio_id: string
        }
        Returns: string
      }
      add_walk_in: {
        Args: {
          p_email: string
          p_mobile: string
          p_name: string
          p_occurrence: string
        }
        Returns: Json
      }
      adjust_stock: {
        Args: {
          p_delta: number
          p_note?: string
          p_product_id: string
          p_reason: string
        }
        Returns: Json
      }
      advance_membership_period: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      advance_membership_period_run: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      ago: { Args: { p_ts: string }; Returns: string }
      ai_call_begin: {
        Args: { p_feature: string; p_input_tokens: number; p_studio_id: string }
        Returns: Json
      }
      ai_call_begin_run: {
        Args: {
          p_feature: string
          p_input_tokens: number
          p_now?: string
          p_studio_id: string
        }
        Returns: Json
      }
      ai_call_finish: {
        Args: {
          p_error: string
          p_id: string
          p_input: number
          p_ok: boolean
          p_output: number
        }
        Returns: undefined
      }
      ai_call_finish_run: {
        Args: {
          p_error: string
          p_id: string
          p_input: number
          p_ok: boolean
          p_output: number
        }
        Returns: undefined
      }
      ai_cap_set: {
        Args: { p_cap_cents: number; p_studio_id: string }
        Returns: Json
      }
      ai_check_run: { Args: { p_studio_id: string }; Returns: Json }
      ai_cost_micros_run: {
        Args: { p_input: number; p_model: string; p_output: number }
        Returns: number
      }
      ai_draft_count: { Args: { p_studio_id: string }; Returns: number }
      ai_draft_gate: { Args: { p_studio_id: string }; Returns: Json }
      ai_may_call_run: {
        Args: { p_feature: string; p_studio_id: string }
        Returns: boolean
      }
      ai_month_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: Json
      }
      ai_post_run: {
        Args: {
          p_log_id: string
          p_purpose: string
          p_request: Json
          p_studio_id: string
        }
        Returns: number
      }
      ai_usage: { Args: { p_studio_id: string }; Returns: Json }
      ai_usage_collect_run: { Args: never; Returns: number }
      apply_flex_minimum_to_future: {
        Args: { p_min: number; p_studio_id: string }
        Returns: Json
      }
      apply_for_shift: {
        Args: {
          p_note?: string
          p_occurrence_id: string
          p_over_cap_ack?: boolean
        }
        Returns: Json
      }
      apply_free_fee_choice: {
        Args: { p_booking_id: string; p_choice: string; p_note: string }
        Returns: undefined
      }
      apply_payment_refund: {
        Args: { p_refund_id: string }
        Returns: undefined
      }
      apply_plan_to_unpaid: {
        Args: {
          p_member_id: string
          p_membership_id: string
          p_studio_id: string
        }
        Returns: string
      }
      approve_availability_submission: {
        Args: { p_submission_id: string }
        Returns: Json
      }
      approve_cover_request: {
        Args: { p_instructor_id?: string; p_mode: string; p_request_id: string }
        Returns: Json
      }
      approve_shift_application: {
        Args: { p_application_id: string }
        Returns: Json
      }
      archive_impact: { Args: { p_id: string; p_kind: string }; Returns: Json }
      archive_record: {
        Args: { p_confirm?: boolean; p_id: string; p_kind: string }
        Returns: Json
      }
      archive_series: {
        Args: { p_confirm?: boolean; p_series_id: string }
        Returns: Json
      }
      assign_instructors: {
        Args: {
          p_confirmed?: boolean
          p_dry_run?: boolean
          p_from?: string
          p_studio_id: string
          p_to?: string
        }
        Returns: Json
      }
      assign_instructors_run: {
        Args: {
          p_dry_run?: boolean
          p_from?: string
          p_studio_id: string
          p_to?: string
        }
        Returns: Json
      }
      assign_invoice_no: { Args: { p_payment_id: string }; Returns: string }
      assign_invoice_no_run: { Args: { p_payment_id: string }; Returns: string }
      assign_occurrences_for_period: {
        Args: {
          p_confirmed?: boolean
          p_instructor_id?: string
          p_occurrence_id: string
          p_scope?: string
          p_until?: string
        }
        Returns: Json
      }
      assign_occurrences_for_period_run: {
        Args: {
          p_confirmed?: boolean
          p_instructor_id?: string
          p_occurrence_id: string
          p_scope?: string
          p_until?: string
        }
        Returns: Json
      }
      attendance_correction_history_run: {
        Args: {
          p_booking_id: string
          p_from: string
          p_reason: string
          p_to: string
        }
        Returns: string
      }
      auth_desk_studios: { Args: never; Returns: string[] }
      auth_instructor_id: { Args: { target: string }; Returns: string }
      auth_manager_studios: { Args: never; Returns: string[] }
      auth_member_ids: { Args: never; Returns: string[] }
      auth_member_live_studios: { Args: never; Returns: string[] }
      auth_member_studios: { Args: never; Returns: string[] }
      auth_participates_in: {
        Args: { p_challenge_id: string }
        Returns: boolean
      }
      auth_role_in: {
        Args: { target: string }
        Returns: Database["public"]["Enums"]["staff_role"]
      }
      auth_staff_studios: { Args: never; Returns: string[] }
      auto_assign_enabled: { Args: { p_studio_id: string }; Returns: boolean }
      auto_confirm_class_pay_run: {
        Args: { p_studio_id?: string }
        Returns: number
      }
      auto_renew_charge_run: {
        Args: { p_membership_id: string; p_reason: string }
        Returns: Json
      }
      auto_renew_due_date_run: {
        Args: { p_membership_id: string }
        Returns: string
      }
      auto_renew_failed_run: {
        Args: { p_purchase_id: string; p_reason: string }
        Returns: undefined
      }
      auto_renew_invite_close: {
        Args: { p_studio_id: string }
        Returns: undefined
      }
      auto_renew_managed_run: {
        Args: { p_membership_id: string }
        Returns: boolean
      }
      auto_renew_method_saved_run: {
        Args: {
          p_brand: string
          p_channel: string
          p_last4: string
          p_purchase_id: string
          p_token_id: string
        }
        Returns: string
      }
      auto_renew_reconcile_run: { Args: never; Returns: Json }
      auto_renew_retry: { Args: { p_membership_id: string }; Returns: Json }
      availability_change_lines: {
        Args: { p_after: Json; p_before: Json }
        Returns: string[]
      }
      availability_conflicts: { Args: { p_studio_id: string }; Returns: Json }
      availability_cycle: {
        Args: { p_period_start?: string; p_studio_id: string }
        Returns: Json
      }
      availability_month_open_run: {
        Args: { p_period: string; p_studio_id: string }
        Returns: boolean
      }
      availability_reminder_board: {
        Args: { p_period_start?: string; p_studio_id: string }
        Returns: Json
      }
      availability_submission_dates: {
        Args: { p_submission_id: string }
        Returns: Json
      }
      availability_submission_rows: {
        Args: { p_submission_id: string }
        Returns: Json
      }
      availability_submission_week: {
        Args: { p_instructor_id: string; p_period_start: string }
        Returns: Json
      }
      award_conversion_bonus: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      award_conversion_bonus_run: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      backfill_all_timelines: { Args: never; Returns: Json }
      backfill_marketing_optin: { Args: never; Returns: number }
      begin_stripe_connect: { Args: { p_studio_id: string }; Returns: string }
      bestie_activate_run: {
        Args: { p_group_id: string; p_payment_id: string }
        Returns: string
      }
      bestie_balance_run: {
        Args: { p_group_id: string; p_reason: string }
        Returns: number
      }
      bestie_begin: {
        Args: { p_occurrence_id: string; p_size: number; p_studio_id: string }
        Returns: {
          amount_cents: number
          credit_applied_cents: number
          currency: string
          group_id: string
          purchase_id: string
        }[]
      }
      bestie_cancel_group: { Args: { p_group_id: string }; Returns: Json }
      bestie_claim: { Args: { p_token: string }; Returns: Json }
      bestie_credit_note_run: { Args: { p_group_id: string }; Returns: Json }
      bestie_credit_split_run: {
        Args: { p_amount: number; p_avail: number }
        Returns: {
          applied: number
          due: number
        }[]
      }
      bestie_cutoff_run: {
        Args: { p_group_id: string }
        Returns: {
          cutoff_at: string
          kind: string
          reminder_at: string
        }[]
      }
      bestie_door_check: {
        Args: { p_booking_id: string; p_ok: boolean }
        Returns: Json
      }
      bestie_free_first_pending_run: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: Json
      }
      bestie_free_note_run: {
        Args: { p_currency: string; p_rel: Json }
        Returns: string
      }
      bestie_group_money: { Args: { p_studio_id: string }; Returns: Json }
      bestie_group_view: { Args: { p_token: string }; Returns: Json }
      bestie_headsup_at_run: {
        Args: { p_group_id: string }
        Returns: {
          late: boolean
          notice_from: string
          send_at: string
        }[]
      }
      bestie_headsup_lines_run: { Args: { p_group_id: string }; Returns: Json }
      bestie_headsup_notice_run: { Args: { p_group_id: string }; Returns: Json }
      bestie_headsup_send_run: { Args: { p_group_id: string }; Returns: string }
      bestie_mark_collected: {
        Args: { p_group_id: string; p_method: string; p_note?: string }
        Returns: Json
      }
      bestie_my_groups: { Args: { p_studio_id: string }; Returns: Json }
      bestie_note_source: {
        Args: { p_studio_id: string; p_tag: string }
        Returns: boolean
      }
      bestie_offer: { Args: { p_studio_id: string }; Returns: Json }
      bestie_on: { Args: { p_studio_id: string }; Returns: boolean }
      bestie_on_run: { Args: { p_studio_id: string }; Returns: boolean }
      bestie_paid_credit_words_run: {
        Args: { p_amount: number; p_credit: number; p_currency: string }
        Returns: string
      }
      bestie_preview_run: { Args: { p_group_id: string }; Returns: Json }
      bestie_price_each_run: {
        Args: { p_size: number; p_studio_id: string }
        Returns: number
      }
      bestie_purchase_done_run: {
        Args: { p_purchase_id: string }
        Returns: string
      }
      bestie_regular_price_run: {
        Args: { p_studio_id: string }
        Returns: number
      }
      bestie_release_free_first_run: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: Json
      }
      bestie_sales_stats: {
        Args: { p_from?: string; p_studio_id: string; p_to?: string }
        Returns: Json
      }
      bestie_seats_held_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      bestie_settle_amount_run: {
        Args: { p_group_id: string }
        Returns: number
      }
      bestie_settle_run: { Args: { p_group_id: string }; Returns: string }
      bestie_settle_sweep: { Args: never; Returns: Json }
      bestie_top_schools: {
        Args: { p_from?: string; p_studio_id: string; p_to?: string }
        Returns: Json
      }
      bestie_topup_begin: {
        Args: { p_group_id: string }
        Returns: {
          amount_cents: number
          credit_applied_cents: number
          currency: string
          purchase_id: string
        }[]
      }
      bestie_topup_paid_run: {
        Args: { p_group_id: string; p_payment_id: string }
        Returns: string
      }
      bestie_when_run: {
        Args: { p_studio_id: string; p_ts: string }
        Returns: string
      }
      book_class: {
        Args: {
          p_member_id: string
          p_membership_id?: string
          p_occurrence_id: string
          p_override_reason?: string
          p_payment_source?: Database["public"]["Enums"]["payment_source"]
          p_source: Database["public"]["Enums"]["booking_source"]
        }
        Returns: Database["public"]["CompositeTypes"]["book_class_result"]
        SetofOptions: {
          from: "*"
          to: "book_class_result"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      book_class_status_ok: {
        Args: { p_status: Database["public"]["Enums"]["member_status"] }
        Returns: boolean
      }
      book_first_free: {
        Args: {
          p_fee_choice?: string
          p_fee_note?: string
          p_member_id?: string
          p_occurrence_id: string
        }
        Returns: Json
      }
      book_first_free_run: { Args: { p_booking_id: string }; Returns: Json }
      book_friend: {
        Args: {
          p_email: string
          p_first: string
          p_last: string
          p_mobile?: string
          p_occurrence_id: string
        }
        Returns: Json
      }
      book_group: {
        Args: {
          p_emails: string[]
          p_group_purchase_id: string
          p_occurrence_id: string
        }
        Returns: Json
      }
      book_guest: {
        Args: {
          p_guest_email: string
          p_guest_first: string
          p_guest_last: string
          p_occurrence_id: string
        }
        Returns: Json
      }
      book_window_occurrences: {
        Args: { p_from: string; p_to: string }
        Returns: {
          assigned_by: string | null
          assignment_confirmed_at: string | null
          assignment_confirmed_by: string | null
          assignment_requested_at: string | null
          attendance_finalised_at: string | null
          booked_at_cutoff: number | null
          booked_at_start: number | null
          booked_count: number
          cancellation_cause:
            | Database["public"]["Enums"]["cancellation_cause"]
            | null
          cancellation_pays: boolean | null
          cancellation_reason: string | null
          cancelled_at: string | null
          capacity: number
          class_type_id: string | null
          committed_at: string | null
          core_min_bookings: number | null
          core_reached_minimum_at: string | null
          created_at: string
          creator_campaign_id: string | null
          creator_tier_saved: Json | null
          day_tier_saved: Json | null
          description: string | null
          ends_at: string
          flex: boolean
          flex_reached_minimum_at: string | null
          free_first_override: string | null
          guarantee_tier: Database["public"]["Enums"]["guarantee_tier"] | null
          held_open_anchor_id: string | null
          held_open_until: string | null
          hidden_from_members: boolean
          id: string
          instructor_checked_in_at: string | null
          instructor_checked_in_by: string | null
          instructor_confirmed_at: string | null
          instructor_id: string | null
          instructor_notes: string | null
          is_demo: boolean
          is_exception: boolean
          is_private: boolean
          location_id: string
          minimum_bookings: number | null
          name: string
          private_type_id: string | null
          reopened_at: string | null
          replaces_occurrence_id: string | null
          room_id: string | null
          series_id: string | null
          series_slot_at: string | null
          shift_alert_sent_at: string | null
          shift_opened_at: string | null
          staffing: Database["public"]["Enums"]["staffing_state"]
          starts_at: string
          status: Database["public"]["Enums"]["occurrence_status"]
          studio_id: string
          substitute_for: string | null
          unrecorded_resolved_at: string | null
          unrecorded_resolved_by: string | null
          unrecorded_resolved_choice: string | null
          updated_at: string
          waitlist_count: number
        }[]
        SetofOptions: {
          from: "*"
          to: "class_occurrences"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      booking_is_join_run: {
        Args: {
          p_member_id: string
          p_membership_id: string
          p_pay: Database["public"]["Enums"]["payment_source"]
          p_studio_id: string
        }
        Returns: boolean
      }
      brand_kit_current: { Args: { p_studio_id: string }; Returns: Json }
      brand_kit_defaults: { Args: { p_studio_id: string }; Returns: Json }
      brand_kit_defaults_run: { Args: { p_studio_id: string }; Returns: Json }
      brand_kit_run_allowed: { Args: { p_studio_id: string }; Returns: Json }
      brand_kit_save: {
        Args: { p_source: string; p_spec: Json; p_studio_id: string }
        Returns: Json
      }
      brand_kit_valid: { Args: { p_spec: Json }; Returns: boolean }
      brief_summary: {
        Args: { p_date: string; p_studio_id: string }
        Returns: string
      }
      bulk_update_series: {
        Args: {
          p_applies_from?: string
          p_change: Json
          p_preview?: boolean
          p_series_ids: string[]
        }
        Returns: Json
      }
      bulk_update_series_run: {
        Args: {
          p_applies_from?: string
          p_change: Json
          p_preview: boolean
          p_series_ids: string[]
        }
        Returns: Json
      }
      calendar_feed: { Args: { p_token: string }; Returns: string }
      calendar_feed_state: {
        Args: { p_kind: string; p_studio_id: string }
        Returns: Json
      }
      campaign_audience: {
        Args: { p_filter: Json; p_studio_id: string }
        Returns: {
          email: string
          first_name: string
          last_name: string
          member_id: string
        }[]
      }
      campaign_audience_for: {
        Args: { p_member_id: string; p_now?: string; p_studio_id: string }
        Returns: string
      }
      campaign_member_matches: {
        Args: { p_conditions: Json; p_member_id: string }
        Returns: boolean
      }
      campaign_preview: { Args: { p_studio_id: string }; Returns: Json }
      campaign_results: { Args: { p_studio_id: string }; Returns: Json }
      campaign_results_sweep: { Args: { p_now?: string }; Returns: number }
      campaign_situation_counts: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      campaign_situation_run: {
        Args: { p_at?: string; p_member_id: string; p_situation: string }
        Returns: boolean
      }
      campaign_status: { Args: { p_campaign_id: string }; Returns: Json }
      cancel_booking: {
        Args: { p_booking_id: string }
        Returns: Database["public"]["CompositeTypes"]["cancel_result"]
        SetofOptions: {
          from: "*"
          to: "cancel_result"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      cancel_campaign: { Args: { p_campaign_id: string }; Returns: Json }
      cancel_group: { Args: { p_group_purchase_id: string }; Returns: Json }
      cancel_occurrence: {
        Args: {
          p_cause?: Database["public"]["Enums"]["cancellation_cause"]
          p_occurrence_id: string
          p_reason?: string
        }
        Returns: Json
      }
      cancel_occurrences_for_period: {
        Args: {
          p_cause?: Database["public"]["Enums"]["cancellation_cause"]
          p_occurrence_id: string
          p_reason?: string
          p_scope?: string
        }
        Returns: Json
      }
      cancel_occurrences_for_period_run: {
        Args: {
          p_cause?: Database["public"]["Enums"]["cancellation_cause"]
          p_occurrence_id: string
          p_reason?: string
          p_scope?: string
        }
        Returns: Json
      }
      carry_forward_roster: {
        Args: { p_month: string; p_studio_id: string }
        Returns: Json
      }
      challenge_finishers: { Args: { p_challenge_id: string }; Returns: Json }
      challenge_goal_line: { Args: { p_challenge_id: string }; Returns: string }
      challenge_overview: { Args: { p_challenge_id: string }; Returns: Json }
      challenge_qualifies: {
        Args: { p_challenge_id: string; p_occurrence_id: string }
        Returns: boolean
      }
      challenge_reward_give: {
        Args: { p_challenge_id: string; p_member_id: string; p_reason: string }
        Returns: Json
      }
      challenge_reward_give_run: {
        Args: {
          p_actor: string
          p_manual?: boolean
          p_participant_id: string
          p_reason: string
        }
        Returns: string
      }
      challenge_reward_line_run: {
        Args: { p_challenge_id: string }
        Returns: string
      }
      challenge_reward_plan_run: {
        Args: { p_challenge_id: string }
        Returns: string
      }
      challenge_reward_set: {
        Args: {
          p_challenge_id: string
          p_classes?: number
          p_first_day?: string
          p_kind: string
          p_last_day?: string
        }
        Returns: Json
      }
      challenge_reward_state_run: {
        Args: { p_participant_id: string }
        Returns: string
      }
      challenge_reward_sweep_run: { Args: never; Returns: number }
      challenge_reward_take_back: {
        Args: { p_challenge_id: string; p_member_id: string; p_reason: string }
        Returns: Json
      }
      challenge_reward_words_run: {
        Args: { p_classes: number }
        Returns: string
      }
      change_line_text: {
        Args: { p_booked: number; p_cancelled: number }
        Returns: string
      }
      change_occurrence_type: {
        Args: {
          p_class_type_id: string
          p_confirmed?: boolean
          p_occurrence_id: string
        }
        Returns: Json
      }
      checkin_code_for: {
        Args: { p_bucket: number; p_member_id: string }
        Returns: string
      }
      checkin_refused_run: {
        Args: {
          p_booking_id: string
          p_extra?: Json
          p_path: string
          p_reason: string
        }
        Returns: Json
      }
      checkin_slug_studio: { Args: { p_slug: string }; Returns: string }
      checkout_hold_class: {
        Args: { p_occurrence_id: string; p_plan_id?: string }
        Returns: Json
      }
      checkout_link_hold: {
        Args: { p_booking_id: string; p_purchase_id: string }
        Returns: boolean
      }
      checkout_rescue_backfill: { Args: { p_now?: string }; Returns: Json }
      checkout_rescue_run: {
        Args: { p_backfill?: boolean; p_now?: string; p_purchase_id: string }
        Returns: string
      }
      choose_pay_at_desk: { Args: { p_booking_id: string }; Returns: Json }
      claim_guarantee_terms: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      claim_guest_purchase_run: {
        Args: { p_member_id: string; p_purchase_id: string }
        Returns: Json
      }
      claim_instructor_account: {
        Args: { p_full_name?: string; p_password: string; p_token: string }
        Returns: Json
      }
      claim_member_account: {
        Args: { p_full_name?: string; p_password: string; p_token: string }
        Returns: Database["public"]["CompositeTypes"]["member_claim"]
        SetofOptions: {
          from: "*"
          to: "member_claim"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      claim_member_by_email: {
        Args: { p_studio_id: string }
        Returns: Database["public"]["CompositeTypes"]["member_claim"]
        SetofOptions: {
          from: "*"
          to: "member_claim"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      claim_ranking: { Args: { p_occurrence_id: string }; Returns: Json }
      claim_waiting_plans: { Args: { p_studio_id: string }; Returns: Json }
      claim_waiting_plans_run: {
        Args: { p_email: string; p_member_id: string; p_studio_id: string }
        Returns: Json
      }
      claiming_enabled: { Args: { p_studio_id: string }; Returns: boolean }
      class_extra_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: {
          class_name: string
          class_type_id: string
          coach: string
          dow: number
          last_full: string
          next_at: string
          slot_time: string
          suggestion: Json
          waited: number
          weeks_counted: number
          weeks_full: number
        }[]
      }
      class_extras: { Args: { p_studio_id: string }; Returns: Json }
      class_money_run: {
        Args: { p_from: string; p_studio_id: string }
        Returns: {
          day: string
          free_seats: number
          income_cents: number
          occurrence_id: string
          seats: number
          starts_at: string
        }[]
      }
      class_open_without_coach: {
        Args: {
          p_booked_count: number
          p_starts_at: string
          p_studio_id: string
        }
        Returns: boolean
      }
      class_overview: {
        Args: { p_all?: boolean; p_studio_id: string }
        Returns: Json
      }
      class_overview_run: {
        Args: { p_all?: boolean; p_now: string; p_studio_id: string }
        Returns: Json
      }
      class_plan: { Args: { p_studio_id: string }; Returns: Json }
      class_plan_apply: {
        Args: { p_from?: string; p_key: string; p_studio_id: string }
        Returns: Json
      }
      class_plan_counts_run: {
        Args: { p_pairs: Json; p_studio_id: string }
        Returns: Json
      }
      class_plan_facts_run: {
        Args: { p_studio_id: string; p_week?: string }
        Returns: Json
      }
      class_plan_label_run: {
        Args: { p_dow: number; p_format: string; p_hr: number; p_type: string }
        Returns: string
      }
      class_plan_moves_run: {
        Args: { p_studio_id: string; p_today?: string }
        Returns: {
          gain_cents: number
          kind: string
          move_key: string
          pairs: Json
          rank: number
          slot_a: Json
          slot_b: Json
          to_type: string
        }[]
      }
      class_plan_slots_run: {
        Args: { p_studio_id: string; p_today?: string }
        Returns: {
          booked: number
          by_week: Json
          class_type_id: string
          costed: number
          dow: number
          empty_weeks: number
          free_seats: number
          holding_cents: number
          hr: number
          income_cents: number
          n_weeks: number
          new_people: number
          pay_cents: number
          ran: number
          sched: number
          seats: number
          type_key: string
          type_name: string
        }[]
      }
      class_seats_used_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      claw_back_conversion_bonus: {
        Args: { p_member_id: string; p_reason: string }
        Returns: Json
      }
      clear_availability_exception: {
        Args: { p_date: string; p_instructor_id: string }
        Returns: number
      }
      clear_month_assignments: {
        Args: {
          p_acknowledge?: boolean
          p_clear_templates?: boolean
          p_month: string
          p_studio_id: string
        }
        Returns: Json
      }
      clear_studio_complimentary: {
        Args: { p_studio_id: string }
        Returns: string
      }
      close_pay_period: { Args: { p_period_id: string }; Returns: Json }
      close_studio: {
        Args: {
          p_confirm?: boolean
          p_ends_at_time?: string
          p_ends_on: string
          p_message?: string
          p_message_html?: string
          p_message_text?: string
          p_notice?: boolean
          p_pays_instructors?: boolean
          p_reason: string
          p_resumes_on?: string
          p_send_emails?: boolean
          p_starts_at_time?: string
          p_starts_on: string
          p_studio_id: string
          p_subject?: string
        }
        Returns: Json
      }
      closure_card_html: {
        Args: { p_name: string; p_when: string }
        Returns: string
      }
      closure_impact: {
        Args: {
          p_ends_at_time?: string
          p_ends_on: string
          p_starts_at_time?: string
          p_starts_on: string
          p_studio_id: string
        }
        Returns: Json
      }
      closure_instructor_test: {
        Args: {
          p_body_text: string
          p_ends_on: string
          p_resumes_on?: string
          p_starts_on: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      closure_notice_test: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_resumes_on?: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      closure_preview: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_ends_on: string
          p_resumes_on: string
          p_starts_on: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      closure_upcoming_block: {
        Args: { p_resume_date: string; p_studio_id: string }
        Returns: {
          html: string
          txt: string
        }[]
      }
      cname: { Args: { p_occ: string }; Returns: string }
      commitment_pending: {
        Args: { p_studio_id: string }
        Returns: {
          booked: number
          cutoff_shape: string
          due_at: string
          instructor_id: string
          is_adjacent: boolean
          local_when: string
          minimum: number
          occ_id: string
          occ_name: string
          past_due: boolean
          short_by: number
          starts_at: string
          tier: Database["public"]["Enums"]["guarantee_tier"]
        }[]
      }
      commitment_report: {
        Args: { p_studio_id: string }
        Returns: {
          average_per_week: number
          earlier_average: number
          ends_on: string
          instructor_id: string
          instructor_name: string
          min_per_week: number
          recent_average: number
          standing: string
          starts_on: string
          target_per_week: number
          trend: string
          weeks_at_or_over: number
          weeks_measured: number
          weeks_under: number
        }[]
      }
      comp_plan_covers_run: {
        Args: { p_member_id: string; p_occurrence_id: string }
        Returns: boolean
      }
      complete_stripe_connect: {
        Args: { p_account_id: string; p_state: string }
        Returns: string
      }
      compute_class_pay: { Args: { p_occurrence_id: string }; Returns: Json }
      compute_class_pay_run: {
        Args: { p_heads?: number; p_occurrence_id: string }
        Returns: Json
      }
      confirm_assignment: { Args: { p_occurrence_id: string }; Returns: Json }
      confirm_class_for_pay: {
        Args: { p_occurrence_id: string; p_reason: string }
        Returns: Json
      }
      confirm_dropin_payment: {
        Args: { p_booking_id: string; p_studio_id: string }
        Returns: boolean
      }
      confirm_month_roster: {
        Args: { p_instructor_id: string; p_month: string }
        Returns: Json
      }
      confirm_occurrence: { Args: { p_occurrence_id: string }; Returns: Json }
      confirm_provisional_seats_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      confirm_series_assignments: {
        Args: { p_series_id: string }
        Returns: Json
      }
      confirm_week: {
        Args: { p_instructor_id: string; p_week_start?: string }
        Returns: Json
      }
      consume_reservation_credit: {
        Args: {
          p_amount_cents: number
          p_member_id: string
          p_studio_id: string
        }
        Returns: number
      }
      convert_booking_to_free_first: {
        Args: {
          p_booking_id: string
          p_fee_choice?: string
          p_fee_note?: string
        }
        Returns: Json
      }
      convert_keep_sweep: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: Json
      }
      convert_keep_sweep_all: { Args: { p_now?: string }; Returns: Json }
      core_classes_for_rescue: {
        Args: { p_booking_id?: string; p_occurrence_id: string }
        Returns: {
          coach_first: string
          day_label: string
          kind: string
          label: string
          n_booked: number
          name: string
          occurrence_id: string
          spots_left: number
          starts_at: string
          time_label: string
        }[]
      }
      cover_available_to: { Args: { p_instructor_id: string }; Returns: Json }
      create_announcement: {
        Args: {
          p_audience: string
          p_body: string
          p_ends_at: string
          p_kind?: string
          p_link_label?: string
          p_link_url?: string
          p_pinned?: boolean
          p_starts_at: string
          p_studio_id: string
          p_title: string
        }
        Returns: string
      }
      create_challenge: {
        Args: {
          p_class_type_ids?: Json
          p_description?: string
          p_ends_on: string
          p_goal_value: number
          p_join_deadline: string
          p_leaderboard?: boolean
          p_reward?: string
          p_starts_on: string
          p_studio_id: string
          p_template_id?: string
          p_title: string
          p_type: Database["public"]["Enums"]["challenge_type"]
        }
        Returns: string
      }
      create_member_invite: {
        Args: { p_days?: number; p_member_id: string }
        Returns: {
          email: string
          expires_at: string
          token: string
        }[]
      }
      create_occurrence: {
        Args: {
          p_capacity?: number
          p_class_type_id: string
          p_ends_at: string
          p_instructor_id?: string
          p_min_bookings?: number
          p_room_id?: string
          p_starts_at: string
          p_studio_id: string
          p_tier?: Database["public"]["Enums"]["guarantee_tier"]
        }
        Returns: Json
      }
      creator_applicant_add: {
        Args: { p_campaign_id: string; p_fields: Json }
        Returns: Json
      }
      creator_applicant_check_run: {
        Args: { p_campaign_id: string; p_email: string; p_handle: string }
        Returns: Json
      }
      creator_applicant_is_mine: {
        Args: { p_applicant_id: string }
        Returns: boolean
      }
      creator_applicant_rows: { Args: { p_campaign_id: string }; Returns: Json }
      creator_applicant_update: {
        Args: { p_applicant_id: string; p_fields: Json }
        Returns: Json
      }
      creator_campaign_overview: {
        Args: { p_campaign_id: string }
        Returns: Json
      }
      creator_campaign_save: {
        Args: { p_fields: Json; p_id: string; p_studio_id: string }
        Returns: Json
      }
      creator_campaign_set_status: {
        Args: { p_campaign_id: string; p_status: string }
        Returns: Json
      }
      creator_campaign_validate_run: {
        Args: { p_fields: Json; p_studio_id: string }
        Returns: Json
      }
      creator_cancel_by_run: { Args: { p_booking_id: string }; Returns: string }
      creator_cancel_line_run: {
        Args: { p_booking_id: string }
        Returns: string
      }
      creator_claim: { Args: { p_token: string }; Returns: Json }
      creator_confirm_winners: {
        Args: {
          p_applicant_ids: string[]
          p_campaign_id: string
          p_reason?: string
          p_round: string
        }
        Returns: Json
      }
      creator_confirmed_payload_run: {
        Args: { p_booking_id: string }
        Returns: Json
      }
      creator_deliverable_is_mine: {
        Args: { p_deliverable_id: string }
        Returns: boolean
      }
      creator_deliverables_line: { Args: { p_list: string[] }; Returns: string }
      creator_deliverables_words: {
        Args: { p_list: string[] }
        Returns: string
      }
      creator_eligible_run: {
        Args: { p_applicant_id: string }
        Returns: boolean
      }
      creator_home: { Args: { p_studio_id: string }; Returns: Json }
      creator_home_preview: { Args: { p_applicant_id: string }; Returns: Json }
      creator_home_run: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: Json
      }
      creator_import: {
        Args: { p_campaign_id: string; p_rows: Json }
        Returns: Json
      }
      creator_intro_offer_run: {
        Args: { p_member_id?: string; p_studio_id: string }
        Returns: Json
      }
      creator_invite: {
        Args: { p_applicant_ids: string[]; p_resend?: boolean }
        Returns: Json
      }
      creator_is_coach_email_run: {
        Args: { p_email: string; p_studio_id: string }
        Returns: boolean
      }
      creator_last_reminded_run: {
        Args: { p_applicant_id: string }
        Returns: string
      }
      creator_leaderboard: {
        Args: { p_campaign_id: string; p_round: string }
        Returns: Json
      }
      creator_link_clean: { Args: { p_text: string }; Returns: string }
      creator_link_ok: { Args: { p_url: string }; Returns: boolean }
      creator_link_unreadable_run: {
        Args: { p_applicant_id: string; p_key: string }
        Returns: boolean
      }
      creator_message_audience: {
        Args: { p_audience: string; p_campaign_id: string; p_ids?: string[] }
        Returns: Json
      }
      creator_message_audience_run: {
        Args: { p_audience: string; p_campaign_id: string; p_ids: string[] }
        Returns: {
          applicant_id: string
          emailed_today: boolean
          emails_off: boolean
          first_name: string
          free_used: boolean
          has_app: boolean
          has_login: boolean
          member_id: string
        }[]
      }
      creator_message_context: {
        Args: { p_campaign_id: string }
        Returns: Json
      }
      creator_message_context_run: {
        Args: { p_campaign_id: string; p_now?: string }
        Returns: Json
      }
      creator_message_fill_run: {
        Args: { p_html: boolean; p_src: string; p_vals: Json }
        Returns: string
      }
      creator_message_history: {
        Args: { p_campaign_id: string }
        Returns: Json
      }
      creator_message_month_run: {
        Args: { p_campaign_id: string; p_month: string; p_now?: string }
        Returns: Json
      }
      creator_message_save: {
        Args: { p_campaign_id: string; p_fields: Json; p_id: string }
        Returns: Json
      }
      creator_message_send: { Args: { p_message_id: string }; Returns: Json }
      creator_message_test: { Args: { p_message_id: string }; Returns: Json }
      creator_next_open_round_run: {
        Args: { p_campaign_id: string; p_round: string }
        Returns: string
      }
      creator_not_selected_line_run: {
        Args: { p_campaign_id: string }
        Returns: string
      }
      creator_numbers_enter: {
        Args: { p_applicant_id: string; p_numbers: Json }
        Returns: Json
      }
      creator_owes_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: string
      }
      creator_points: {
        Args: {
          p_comments: number
          p_likes: number
          p_reposts: number
          p_shares: number
          p_views: number
        }
        Returns: number
      }
      creator_post_key: { Args: { p_url: string }; Returns: string }
      creator_prize_plan_run: {
        Args: { p_campaign_id: string }
        Returns: string
      }
      creator_prize_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: Json
      }
      creator_progress_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: Json
      }
      creator_read_alert_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: string
      }
      creator_read_apply_run: {
        Args: { p_code: number; p_content: Json; p_job_id: string }
        Returns: undefined
      }
      creator_read_begin_run: {
        Args: {
          p_by?: string
          p_kind: string
          p_now?: string
          p_only?: string
          p_studio_id: string
        }
        Returns: string
      }
      creator_read_due_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: string
      }
      creator_read_finish_run: {
        Args: { p_run_id: string }
        Returns: undefined
      }
      creator_read_items_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: {
          applicant_id: string
          campaign_id: string
          lock_on: string
          post_key: string
          round: string
          url: string
        }[]
      }
      creator_read_next_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: string
      }
      creator_read_now: { Args: { p_campaign_id: string }; Returns: Json }
      creator_read_post_run: {
        Args: { p_job_id: string; p_step: string }
        Returns: undefined
      }
      creator_reel_score_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: Json
      }
      creator_remind: {
        Args: { p_applicant_ids?: string[]; p_campaign_id: string }
        Returns: Json
      }
      creator_remind_payload_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: Json
      }
      creator_remind_preview: {
        Args: { p_applicant_ids?: string[]; p_campaign_id: string }
        Returns: Json
      }
      creator_reminded_today_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: boolean
      }
      creator_reminder_payload_run: {
        Args: { p_booking_id: string }
        Returns: Json
      }
      creator_reminder_state: { Args: { p_campaign_id: string }; Returns: Json }
      creator_request_fix: {
        Args: { p_applicant_id: string; p_kind: string; p_note: string }
        Returns: Json
      }
      creator_round_lock_run: {
        Args: { p_campaign_id: string; p_round: string }
        Returns: string
      }
      creator_round_of_run: {
        Args: { p_applicant_id: string }
        Returns: string
      }
      creator_round_ranking_run: {
        Args: { p_campaign_id: string; p_now?: string; p_round: string }
        Returns: {
          applicant_id: string
          place: number
          points: number
          posted_at: string
          score: Json
        }[]
      }
      creator_round_set_cap: {
        Args: { p_campaign_id: string; p_cap: number; p_month: string }
        Returns: Json
      }
      creator_round_taken_run: {
        Args: { p_campaign_id: string; p_month: string }
        Returns: number
      }
      creator_score: {
        Args: {
          p_applicant_id: string
          p_note?: string
          p_round: string
          p_score: number
        }
        Returns: Json
      }
      creator_session_short_run: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      creator_session_state: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      creator_set_decision: {
        Args: {
          p_applicant_ids: string[]
          p_decision: string
          p_round?: string
        }
        Returns: Json
      }
      creator_set_followers: {
        Args: { p_applicant_id: string; p_count: number }
        Returns: Json
      }
      creator_staff_add_board: { Args: { p_studio_id: string }; Returns: Json }
      creator_staff_submit: {
        Args: { p_applicant_id: string; p_fields: Json }
        Returns: Json
      }
      creator_status_run: {
        Args: { p_applicant_id: string; p_now?: string }
        Returns: string
      }
      creator_submit_insights: {
        Args: {
          p_applicant_id: string
          p_likes?: number
          p_paths: string[]
          p_reach?: number
          p_saves?: number
          p_shares?: number
          p_views?: number
        }
        Returns: Json
      }
      creator_submit_post: {
        Args: {
          p_applicant_id: string
          p_post_url?: string
          p_reel_url?: string
          p_story_path?: string
        }
        Returns: Json
      }
      creator_submit_visit_reel: {
        Args: { p_reel_url: string; p_visit_id: string }
        Returns: Json
      }
      creator_suggest_open_run: {
        Args: { p_campaign_id: string; p_now?: string; p_round: string }
        Returns: boolean
      }
      creator_upload_check_run: {
        Args: { p_applicant_id: string; p_path: string }
        Returns: number
      }
      creator_upload_path_is_mine: {
        Args: { p_name: string }
        Returns: boolean
      }
      creator_upsell_run: { Args: { p_member_id: string }; Returns: Json }
      creator_winners_words: { Args: { p_n: number }; Returns: string }
      creator_withdraw_prize: {
        Args: { p_applicant_id: string; p_note: string }
        Returns: Json
      }
      credit_add: {
        Args: {
          p_amount: number
          p_member_id: string
          p_note?: string
          p_reason: string
        }
        Returns: Json
      }
      credit_remove: {
        Args: { p_amount: number; p_member_id: string; p_reason: string }
        Returns: Json
      }
      credit_take_run: {
        Args: {
          p_amount: number
          p_member_id: string
          p_reason: string
          p_transfer: string
        }
        Returns: Json
      }
      credit_transfer: {
        Args: {
          p_amount: number
          p_from: string
          p_reason: string
          p_to: string
        }
        Returns: Json
      }
      cron_slow_count_run: { Args: { p_since: string }; Returns: number }
      current_waiver: { Args: { p_studio_id: string }; Returns: Json }
      daily_money_check: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_absent_cards: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_activity: {
        Args: { p_limit?: number; p_studio_id: string }
        Returns: Json
      }
      dashboard_ai_setting: { Args: { p_key: string }; Returns: string }
      dashboard_challenge_kpi: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_facts: {
        Args: {
          p_for_date?: string
          p_kind: string
          p_studio_id: string
          p_subject_id?: string
        }
        Returns: Json
      }
      dashboard_forecast_cents: {
        Args: { p_studio_id: string }
        Returns: number
      }
      dashboard_forecast_min_months: { Args: never; Returns: number }
      dashboard_free_first_kpi: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_free_first_members: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      dashboard_guest_kpi: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_health: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_heatmap: {
        Args: { p_days?: number; p_studio_id: string }
        Returns: Json
      }
      dashboard_kpis: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_money_text: {
        Args: { p_cents: number; p_currency: string }
        Returns: string
      }
      dashboard_month: {
        Args: { p_month?: string; p_studio_id: string }
        Returns: Json
      }
      dashboard_narrative: {
        Args: {
          p_for_date?: string
          p_kind: string
          p_studio_id: string
          p_subject_id?: string
        }
        Returns: Json
      }
      dashboard_occupancy_30d: {
        Args: { p_studio_id: string }
        Returns: {
          booked: number
          capacity: number
          instructor: string
          name: string
          occurrence_id: string
          pct: number
          room: string
          starts_at: string
        }[]
      }
      dashboard_payments_on: {
        Args: { p_date: string; p_studio_id: string }
        Returns: {
          amount_cents: number
          currency: string
          item: string
          member_id: string
          member_name: string
          method: string
          paid_at: string
          payment_id: string
          recorded_by: string
        }[]
      }
      dashboard_pct_floor: { Args: never; Returns: number }
      dashboard_recent_bookings: {
        Args: { p_limit?: number; p_studio_id: string }
        Returns: {
          class_name: string
          detail: string
          happened_at: string
          kind: string
          member_name: string
          starts_at: string
          when_label: string
        }[]
      }
      dashboard_revenue: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: Json
      }
      dashboard_source_label: { Args: { p_src: string }; Returns: string }
      dashboard_tasks: { Args: { p_studio_id: string }; Returns: Json }
      dashboard_today_classes: {
        Args: { p_date: string; p_studio_id: string }
        Returns: Json
      }
      dashboard_trend: {
        Args: { p_basis: string; p_now: number; p_prior: number }
        Returns: Json
      }
      decline_cover_request: {
        Args: { p_reason?: string; p_request_id: string }
        Returns: Json
      }
      decline_directed_cover: { Args: { p_request_id: string }; Returns: Json }
      decline_shift_application: {
        Args: { p_application_id: string; p_reason?: string }
        Returns: Json
      }
      delete_announcement: { Args: { p_id: string }; Returns: Json }
      delete_member: { Args: { p_member_id: string }; Returns: Json }
      delete_member_run: {
        Args: {
          p_member_id: string
          p_merged_into?: string
          p_send_email?: boolean
        }
        Returns: undefined
      }
      delete_my_account: { Args: never; Returns: undefined }
      deliver_notification: {
        Args: { p_notification_id: string }
        Returns: number
      }
      demand_act: {
        Args: {
          p_action: string
          p_applies_from?: string
          p_confirm_cancel?: boolean
          p_occurrence_id: string
          p_occurrence_ids?: string[]
          p_scope?: string
          p_set_series?: boolean
        }
        Returns: Json
      }
      demand_coach_core_count_run: {
        Args: { p_instructor_id: string; p_week: string }
        Returns: number
      }
      demand_flex_class_run: {
        Args: { p_min: number; p_occurrence_id: string }
        Returns: Json
      }
      demand_layer: { Args: { p_studio_id: string }; Returns: Json }
      demand_rollup_run: {
        Args: { p_studio_id: string; p_today?: string }
        Returns: Json
      }
      demand_rollup_sweep_all: { Args: { p_now?: string }; Returns: Json }
      demand_signal_record: {
        Args: { p_kind: string; p_occurrence_id: string; p_reason?: string }
        Returns: boolean
      }
      demand_slot_classes: { Args: { p_occurrence_id: string }; Returns: Json }
      demand_weekday_tier_run: {
        Args: {
          p_dow: number
          p_from: string
          p_hr: number
          p_min: number
          p_series_id: string
          p_tier: Database["public"]["Enums"]["guarantee_tier"]
        }
        Returns: Json
      }
      demo_purge_census: { Args: { p_studio_id: string }; Returns: Json }
      demo_purge_preview: { Args: { p_studio_id: string }; Returns: Json }
      desk_member_credit: {
        Args: { p_member: string; p_occurrence: string }
        Returns: number
      }
      discount_code_batches_list: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      discount_code_cancel: { Args: { p_code_id: string }; Returns: Json }
      discount_code_check_run: {
        Args: {
          p_at?: string
          p_code: string
          p_email: string
          p_list_cents: number
          p_member_id: string
          p_plan_id: string
          p_private: boolean
          p_studio_id: string
        }
        Returns: Json
      }
      discount_code_create_batch: {
        Args: {
          p_count: number
          p_ends: string
          p_name: string
          p_pct: number
          p_plan_ids: string[]
          p_private?: boolean
          p_product_ids?: string[]
          p_starts: string
          p_studio_id: string
        }
        Returns: Json
      }
      discount_code_create_shared: {
        Args: {
          p_code: string
          p_ends: string
          p_max_uses: number
          p_name: string
          p_pct: number
          p_plan_ids: string[]
          p_private?: boolean
          p_product_ids?: string[]
          p_starts: string
          p_studio_id: string
        }
        Returns: Json
      }
      discount_code_hold_run: {
        Args: {
          p_amount_off_cents: number
          p_batch_id: string
          p_code_id: string
          p_email: string
          p_list_cents: number
          p_member_id: string
          p_plan_id: string
          p_private_occurrence_id: string
          p_studio_id: string
        }
        Returns: string
      }
      discount_code_image_set: {
        Args: { p_batch_id: string; p_url: string }
        Returns: Json
      }
      discount_code_prefix: { Args: { p_studio_id: string }; Returns: string }
      discount_code_preview: {
        Args: {
          p_code: string
          p_member_id?: string
          p_plan_id?: string
          p_private_type_id?: string
          p_product_id?: string
          p_quantity?: number
          p_studio_id: string
        }
        Returns: Json
      }
      discount_code_price_run: {
        Args: {
          p_at?: string
          p_code: string
          p_email: string
          p_member_id: string
          p_plan_id: string
        }
        Returns: Json
      }
      discount_code_random: { Args: { p_len: number }; Returns: string }
      discount_code_return_run: {
        Args: { p_payment_id: string }
        Returns: boolean
      }
      discount_code_rows: { Args: { p_batch_id: string }; Returns: Json }
      discount_code_validate_batch_run: {
        Args: {
          p_ends: string
          p_name: string
          p_pct: number
          p_plan_ids: string[]
          p_private: boolean
          p_product_ids: string[]
          p_starts: string
          p_studio_id: string
        }
        Returns: string
      }
      dismiss_announcement: { Args: { p_id: string }; Returns: Json }
      dismiss_setup_item: {
        Args: { p_dismissed?: boolean; p_key: string; p_studio_id: string }
        Returns: boolean
      }
      dismiss_task: { Args: { p_task_id: string }; Returns: Json }
      dispatch_push: { Args: never; Returns: Json }
      draft_facts: { Args: { p_studio_id: string }; Returns: Json }
      earth_distance_m: {
        Args: { lat1: number; lat2: number; lng1: number; lng2: number }
        Returns: number
      }
      effective_free_first: { Args: { p_occurrence_id: string }; Returns: Json }
      email_delivery_failures: {
        Args: { p_studio_id: string }
        Returns: {
          n: number
          reason: string
          template_key: string
        }[]
      }
      email_markup_text: { Args: { p_src: string }; Returns: string }
      email_on_accent: { Args: { p_hex: string }; Returns: string }
      end_membership: {
        Args: {
          p_keep_credits?: boolean
          p_membership_id: string
          p_reason?: string
        }
        Returns: Json
      }
      end_series: {
        Args: { p_confirm?: boolean; p_ends_on?: string; p_series_id: string }
        Returns: Json
      }
      ensure_campaign_defaults: {
        Args: { p_studio_id: string }
        Returns: number
      }
      ensure_checkin_slug: { Args: { p_studio_id: string }; Returns: string }
      ensure_pay_period: {
        Args: { p_on: string; p_studio_id: string }
        Returns: {
          closed_at: string | null
          closed_by: string | null
          created_at: string
          ends_on: string
          id: string
          is_demo: boolean
          starts_on: string
          status: Database["public"]["Enums"]["pay_period_status"]
          studio_id: string
        }
        SetofOptions: {
          from: "*"
          to: "pay_periods"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      evaluate_commitment: { Args: { p_occurrence_id: string }; Returns: Json }
      excuse_infraction: {
        Args: { p_infraction_id: string; p_reason: string }
        Returns: Json
      }
      expire_group_purchases: { Args: never; Returns: number }
      expire_lapsed_memberships_run: {
        Args: { p_include_stale: boolean; p_note: string }
        Returns: Json
      }
      expire_membership_run: {
        Args: { p_membership_id: string; p_note: string; p_reason: string }
        Returns: number
      }
      extend_membership: {
        Args: {
          p_membership_id: string
          p_new_expires_on: string
          p_reason: string
        }
        Returns: Json
      }
      extend_trial: {
        Args: { p_days: number; p_studio_id: string }
        Returns: string
      }
      finalise_attendance_sweep: { Args: never; Returns: Json }
      finalise_pay_true_up: { Args: { p_occurrence_id: string }; Returns: Json }
      first_class_offer_core_ok_run: {
        Args: { p_booking_id: string; p_member_id: string }
        Returns: boolean
      }
      first_class_offer_line_run: {
        Args: { p_studio_id: string }
        Returns: string
      }
      first_class_offer_live_run: {
        Args: { p_at?: string; p_member_id: string }
        Returns: Json
      }
      first_class_offer_plan_ids_run: {
        Args: { p_studio_id: string }
        Returns: string[]
      }
      first_class_offer_remind_at: {
        Args: { p_expires: string; p_tz: string }
        Returns: string
      }
      first_class_offer_send_at: {
        Args: { p_end: string; p_tz: string }
        Returns: string
      }
      first_class_offer_settings: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      first_class_offer_settings_save: {
        Args: {
          p_amount_cents: number
          p_enabled: boolean
          p_hours: number
          p_kind: string
          p_pct: number
          p_plan_ids: string[]
          p_studio_id: string
        }
        Returns: Json
      }
      first_class_offer_stats: {
        Args: { p_from?: string; p_studio_id: string; p_to?: string }
        Returns: Json
      }
      first_class_offer_sweep: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: Json
      }
      first_class_offer_sweep_all: { Args: never; Returns: Json }
      first_class_offer_takes_over_run: {
        Args: { p_booking_id: string; p_member_id: string }
        Returns: boolean
      }
      flex_cancel_suggestions_run: {
        Args: { p_member_id: string; p_occurrence_id: string }
        Returns: {
          html: string
          txt: string
        }[]
      }
      flex_cutoff_words: { Args: { p_studio_id: string }; Returns: string }
      flex_deadline_for: {
        Args: { p_occurrence_id: string }
        Returns: {
          deadline_at: string
          mode: string
        }[]
      }
      flex_deadline_for_run: {
        Args: { p_occurrence_id: string }
        Returns: {
          deadline_at: string
          mode: string
        }[]
      }
      flex_emptied_run: { Args: { p_occurrence_id: string }; Returns: Json }
      flex_minimum_mismatch_count: {
        Args: { p_studio_id: string }
        Returns: number
      }
      flex_move: {
        Args: { p_booking_id: string; p_target_occurrence_id: string }
        Returns: Json
      }
      flex_move_offer: { Args: { p_booking_id: string }; Returns: Json }
      flex_move_options_run: {
        Args: {
          p_booking_id?: string
          p_limit?: number
          p_member_id: string
          p_source_id: string
        }
        Returns: {
          coach_first: string
          day_label: string
          kind: string
          label: string
          name: string
          occurrence_id: string
          spots_left: number
          starts_at: string
          time_label: string
        }[]
      }
      flex_moves_saved: {
        Args: { p_month?: string; p_studio_id: string }
        Returns: Json
      }
      flex_nudge_block_run: {
        Args: { p_booking_id: string; p_state: Json }
        Returns: {
          html: string
          txt: string
        }[]
      }
      flex_nudge_state_run: { Args: { p_booking_id: string }; Returns: Json }
      flex_nudge_sweep_run: { Args: { p_now?: string }; Returns: number }
      flex_offer_opened: {
        Args: { p_booking_id: string; p_source?: string }
        Returns: boolean
      }
      flex_pending: {
        Args: { p_studio_id: string }
        Returns: {
          booked: number
          due_at: string
          local_when: string
          minimum: number
          occ_id: string
          occ_name: string
          paid_count: number
          past_due: boolean
          reached_minimum: boolean
          short_by: number
          starts_at: string
          unpaid_count: number
        }[]
      }
      flex_pending_free_seats: {
        Args: { p_studio_id: string }
        Returns: {
          due: number
          n: number
          occurrence_id: string
          paid: number
          waived: number
        }[]
      }
      flex_report: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: Json
      }
      flex_rescue_block: {
        Args: { p_booking_id: string }
        Returns: {
          html: string
          txt: string
        }[]
      }
      fmt_clock: {
        Args: { p_format?: string; p_ts: string; p_tz: string }
        Returns: string
      }
      fmt_clock_s: { Args: { p_studio: string; p_ts: string }; Returns: string }
      fmt_money: {
        Args: { p_cents: number; p_currency: string }
        Returns: string
      }
      force_commit_occurrence: {
        Args: { p_occurrence_id: string; p_reason: string }
        Returns: Json
      }
      free_due_sent: {
        Args: { p_before?: string; p_booking_id: string }
        Returns: boolean
      }
      free_first_class_list: {
        Args: { p_studio_id: string }
        Returns: {
          capacity: number
          duration_min: number
          free_bookable: boolean
          headcount: number
          instructor_avatar: string
          instructor_first: string
          name: string
          occ_book_by: string
          occ_committed: boolean
          occ_flex: boolean
          occ_min: number
          occ_paid_count: number
          occ_reached_minimum: boolean
          occurrence_id: string
          room_name: string
          starts_at: string
        }[]
      }
      free_first_eligibility: {
        Args: {
          p_exclude_booking?: string
          p_member_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      free_first_eligibility_run: {
        Args: {
          p_exclude_booking?: string
          p_member_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      free_first_eligible_classes_run: {
        Args: {
          p_member_id: string
          p_min_headcount?: number
          p_studio_id: string
        }
        Returns: {
          capacity: number
          duration_min: number
          free_bookable: boolean
          headcount: number
          instructor_avatar: string
          instructor_first: string
          name: string
          occ_book_by: string
          occ_committed: boolean
          occ_flex: boolean
          occ_min: number
          occ_paid_count: number
          occ_reached_minimum: boolean
          occurrence_id: string
          room_name: string
          starts_at: string
        }[]
      }
      free_first_report: { Args: { p_studio_id: string }; Returns: Json }
      free_seat_fee_settled_run: {
        Args: { p_booking_id: string }
        Returns: boolean
      }
      free_seat_reservation_state: {
        Args: { p_booking_id: string }
        Returns: Json
      }
      free_seat_reservation_state_run: {
        Args: { p_booking_id: string }
        Returns: Json
      }
      freeze_membership: {
        Args: { p_membership_id: string; p_until: string }
        Returns: Json
      }
      friend_invite_backfill_run: { Args: never; Returns: number }
      friend_invite_card_run: { Args: { p_member_id: string }; Returns: Json }
      friend_invite_claim_run: {
        Args: {
          p_backfill: boolean
          p_booking_id: string
          p_membership_id: string
          p_period_start: string
        }
        Returns: boolean
      }
      friend_invite_state_run: {
        Args: { p_booking_id: string }
        Returns: string
      }
      friend_invite_sync_run: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      friend_packages_run: {
        Args: { p_member_id: string }
        Returns: {
          booking_id: string
          ends_at: string
          membership_id: string
          period_start: string
          plan_name: string
          plan_type: Database["public"]["Enums"]["plan_type"]
          pos: number
          state: string
        }[]
      }
      friend_plan_name: { Args: { p_name: string }; Returns: string }
      friend_refusal_sentence: {
        Args: {
          p_first: string
          p_plan?: string
          p_reason: string
          p_studio: string
        }
        Returns: string
      }
      generate_all_occurrences: { Args: never; Returns: Json }
      generate_all_occurrences_for: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      generate_demo_data: { Args: { p_studio_id: string }; Returns: Json }
      generate_morning_brief: {
        Args: { p_for_date?: string; p_studio_id: string }
        Returns: Json
      }
      generate_occurrences: {
        Args: { p_from?: string; p_horizon_days?: number; p_series_id: string }
        Returns: Json
      }
      gift_card_begin: {
        Args: {
          p_amount_cents: number
          p_buyer_email?: string
          p_buyer_name?: string
          p_delivery_date?: string
          p_message?: string
          p_recipient_email?: string
          p_recipient_name?: string
          p_studio_id: string
        }
        Returns: {
          amount_cents: number
          apple_pay_verified: boolean
          currency: string
          purchase_id: string
          secret_key_ciphertext: string
          test_mode: boolean
        }[]
      }
      gift_card_redeem: { Args: { p_code: string }; Returns: Json }
      gift_card_resend: { Args: { p_gift_card_id: string }; Returns: Json }
      gift_card_void: {
        Args: { p_gift_card_id: string; p_reason: string }
        Returns: Json
      }
      gift_code: { Args: { p_studio_id: string }; Returns: string }
      grant_complimentary_membership: {
        Args: {
          p_ends_on?: string
          p_member_id: string
          p_plan_id: string
          p_reason?: string
        }
        Returns: Json
      }
      group_email_check_run: {
        Args: { p_member_ids: string[]; p_studio_id: string }
        Returns: {
          member_id: string
          name: string
          reason: string
        }[]
      }
      growth_apply: {
        Args: {
          p_occurrence_id: string
          p_raise_budget?: boolean
          p_scope: string
          p_tier: string
        }
        Returns: Json
      }
      growth_dismiss: { Args: { p_occurrence_id: string }; Returns: Json }
      growth_insights: {
        Args: { p_studio_id: string; p_week: string }
        Returns: Json
      }
      growth_number_word: { Args: { p_n: number }; Returns: string }
      guarantee_report: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: Json
      }
      guest_pass_eligibility: {
        Args: { p_email: string; p_host_member_id: string; p_studio_id: string }
        Returns: Json
      }
      guest_pass_report: { Args: { p_studio_id: string }; Returns: Json }
      guest_purchases_unclaimed: {
        Args: { p_studio_id: string }
        Returns: {
          amount_cents: number
          buyer_email: string
          buyer_name: string
          buyer_phone: string
          currency: string
          days_waiting: number
          paid_at: string
          payment_id: string
          plan_name: string
          purchase_id: string
          status: string
        }[]
      }
      ics_calendar: {
        Args: { p_method: string; p_vevents: string }
        Returns: string
      }
      ics_dt: { Args: { p_ts: string }; Returns: string }
      ics_escape: { Args: { p: string }; Returns: string }
      ics_fold: { Args: { p: string }; Returns: string }
      ics_instructor_vevent: {
        Args: {
          p_attendee_email?: string
          p_cancelled: boolean
          p_occurrence_id: string
          p_organizer_email?: string
        }
        Returns: string
      }
      ics_member_vevent: {
        Args: {
          p_attendee_email?: string
          p_cancelled: boolean
          p_member_id: string
          p_occurrence_id: string
          p_organizer_email?: string
        }
        Returns: string
      }
      ics_prop: { Args: { p_name: string; p_value: string }; Returns: string }
      ics_studio_location: { Args: { p_studio_id: string }; Returns: string }
      ics_vevent: {
        Args: {
          p_attendee?: string
          p_cancelled: boolean
          p_description: string
          p_end: string
          p_location: string
          p_organizer?: string
          p_seq: number
          p_start: string
          p_summary: string
          p_uid: string
          p_url: string
        }
        Returns: string
      }
      import_commit: { Args: { p_import_id: string }; Returns: Json }
      import_dry_run: { Args: { p_import_id: string }; Returns: Json }
      import_member_status: {
        Args: { p: string }
        Returns: Database["public"]["Enums"]["member_status"]
      }
      import_membership_status: {
        Args: { p: string }
        Returns: Database["public"]["Enums"]["membership_status"]
      }
      import_rollback: { Args: { p_import_id: string }; Returns: Json }
      inbound_reply_body: { Args: { p_text: string }; Returns: string }
      insight_threshold: {
        Args: { p_key: string; p_studio_id: string }
        Returns: number
      }
      insight_thresholds: {
        Args: { p_keys: string[]; p_studio_id: string }
        Returns: Json
      }
      instructor_announcements: { Args: { p_studio_id: string }; Returns: Json }
      instructor_assignment_requests: {
        Args: { p_instructor_id: string }
        Returns: {
          local_date: string
          local_end: string
          local_start: string
          name: string
          occurrence_id: string
          room_name: string
          series_id: string
          series_name: string
        }[]
      }
      instructor_availability_week: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_available_at: {
        Args: {
          p_ends_at: string
          p_instructor_id: string
          p_starts_at: string
        }
        Returns: boolean
      }
      instructor_available_at_run: {
        Args: {
          p_ends_at: string
          p_instructor_id: string
          p_starts_at: string
        }
        Returns: boolean
      }
      instructor_block_dates: {
        Args: { p_from: string; p_reason?: string; p_to: string }
        Returns: Json
      }
      instructor_brand_kit: { Args: never; Returns: Json }
      instructor_can_claim_month: {
        Args: { p_instructor_id: string; p_month: string }
        Returns: boolean
      }
      instructor_claim_horizon: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_claimable: {
        Args: { p_instructor_id: string; p_month: string }
        Returns: Json
      }
      instructor_class_ics: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      instructor_colleagues: {
        Args: { p_instructor_id: string }
        Returns: {
          display_name: string
          has_login: boolean
          instructor_id: string
        }[]
      }
      instructor_confirm_class: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      instructor_core_cap: {
        Args: { p_instructor_id: string }
        Returns: number
      }
      instructor_digest_block: {
        Args: { p_date: string; p_instructor_id: string; p_studio_id: string }
        Returns: Json
      }
      instructor_guide_mark: { Args: { p_hint: string }; Returns: undefined }
      instructor_invite_preview: { Args: { p_token: string }; Returns: Json }
      instructor_invite_status: { Args: { p_studio_id: string }; Returns: Json }
      instructor_month_covered: {
        Args: { p_instructor_id: string; p_period_start: string }
        Returns: string
      }
      instructor_month_ics: {
        Args: { p_month: string; p_studio_id: string }
        Returns: string
      }
      instructor_month_vevents: {
        Args: { p_instructor_id: string; p_month: string; p_studio_id: string }
        Returns: string
      }
      instructor_next_teaching_week: {
        Args: { p_instructor_id: string; p_today?: string }
        Returns: string
      }
      instructor_notifications: {
        Args: { p_instructor_id: string; p_limit?: number }
        Returns: Json
      }
      instructor_open_classes: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_pay_periods: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_pay_summary: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_pending_claims: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_portal_url: {
        Args: { p_path: string; p_studio_id: string }
        Returns: string
      }
      instructor_qualified: {
        Args: { p_class_type_id: string; p_instructor_id: string }
        Returns: boolean
      }
      instructor_rate_at: {
        Args: { p_instructor_id: string; p_on: string }
        Returns: {
          base_rate_cents: number
          created_at: string
          created_by: string | null
          currency: string
          duo_rate_cents: number | null
          effective_from: string
          full_house_bonus_cents: number
          full_house_total_cents: number | null
          id: string
          instructor_id: string
          is_demo: boolean
          note: string | null
          pay_model: Database["public"]["Enums"]["pay_model"]
          pay_tier: string | null
          per_head_rate_cents: number
          per_head_threshold: number
          private_rate_cents: number | null
          studio_id: string
          trio_rate_cents: number | null
        }
        SetofOptions: {
          from: "*"
          to: "instructor_rate_versions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      instructor_rate_at_run: {
        Args: { p_instructor_id: string; p_on: string }
        Returns: {
          base_rate_cents: number
          created_at: string
          created_by: string | null
          currency: string
          duo_rate_cents: number | null
          effective_from: string
          full_house_bonus_cents: number
          full_house_total_cents: number | null
          id: string
          instructor_id: string
          is_demo: boolean
          note: string | null
          pay_model: Database["public"]["Enums"]["pay_model"]
          pay_tier: string | null
          per_head_rate_cents: number
          per_head_threshold: number
          private_rate_cents: number | null
          studio_id: string
          trio_rate_cents: number | null
        }
        SetofOptions: {
          from: "*"
          to: "instructor_rate_versions"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      instructor_recognition: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_reliability: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      instructor_resolve_code: {
        Args: { p_code: string; p_occurrence_id: string }
        Returns: {
          email: string
          first_name: string
          last_name: string
          member_id: string
        }[]
      }
      instructor_roster: { Args: { p_occurrence_id: string }; Returns: Json }
      instructor_roster_notes: {
        Args: { p_occurrence_id: string }
        Returns: {
          drifting: boolean
          first_timer: boolean
          intro_window_ends: string
          member_id: string
          member_name: string
          usual_class: string
        }[]
      }
      instructor_roster_pay: {
        Args: { p_occurrence: string }
        Returns: {
          booking_id: string
          due_cents: number
          member_id: string
          member_name: string
          paid: boolean
          payment_source: string
        }[]
      }
      instructor_schedule_post_data: {
        Args: { p_core_only?: boolean; p_from: string; p_to: string }
        Returns: Json
      }
      instructor_scope: { Args: { p_occurrence: string }; Returns: string }
      instructor_time_off: {
        Args: never
        Returns: {
          class_count: number
          from_date: string
          is_past: boolean
          reason: string
          to_date: string
        }[]
      }
      instructor_time_off_classes: {
        Args: { p_from: string; p_to: string }
        Returns: {
          class_name: string
          occurrence_id: string
          when_label: string
        }[]
      }
      instructor_unblock_dates: {
        Args: { p_from: string; p_to: string }
        Returns: Json
      }
      instructor_user_id: { Args: { p_instructor_id: string }; Returns: string }
      instructor_valid_on: {
        Args: { p_instructor_id: string; p_on: string }
        Returns: boolean
      }
      instructor_week:
        | {
            Args: { p_from: string; p_instructor_id: string; p_to: string }
            Returns: Json
          }
        | {
            Args: { p_instructor_id: string; p_week_start?: string }
            Returns: Json
          }
      instructor_week_claim_load: {
        Args: { p_at: string; p_instructor_id: string }
        Returns: Json
      }
      instructor_weekly_load: {
        Args: { p_instructor_id: string; p_weeks?: number }
        Returns: {
          classes: number
          week_start: string
        }[]
      }
      intro_window: {
        Args: { p_member_id: string; p_now?: string }
        Returns: Json
      }
      invite_instructor: {
        Args: { p_days?: number; p_email: string; p_instructor_id: string }
        Returns: Json
      }
      invite_member: {
        Args: { p_days?: number; p_member_id: string }
        Returns: Json
      }
      invite_members_bulk: {
        Args: { p_days?: number; p_member_ids?: string[]; p_studio_id: string }
        Returns: Json
      }
      invite_staff: {
        Args: {
          p_email: string
          p_name?: string
          p_role: Database["public"]["Enums"]["staff_role"]
        }
        Returns: Json
      }
      is_desk_up: { Args: { target: string }; Returns: boolean }
      is_manager_up: { Args: { target: string }; Returns: boolean }
      is_owner: { Args: { target: string }; Returns: boolean }
      is_platform_admin: { Args: never; Returns: boolean }
      is_service_context: { Args: never; Returns: boolean }
      is_this_instructor: {
        Args: { p_instructor_id: string }
        Returns: boolean
      }
      join_challenge: {
        Args: { p_challenge_id: string; p_member_id?: string }
        Returns: Json
      }
      join_coach_teaches_run: {
        Args: { p_member_id: string; p_occurrence_id: string }
        Returns: boolean
      }
      late_cancel_returns: {
        Args: { p_booking_ids: string[]; p_studio_id: string }
        Returns: {
          booking_id: string
          returned_at: string
          returned_by: string
          seat_kind: string
        }[]
      }
      late_cancel_seat_kind: { Args: { p_booking_id: string }; Returns: string }
      late_flex_anchor_run: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      late_flex_back_on_run: {
        Args: { p_occurrence_id: string; p_reopen_key: string }
        Returns: string
      }
      late_flex_book_by_run: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      late_flex_collapse_run: { Args: { p_studio_id: string }; Returns: number }
      late_flex_hold_anchor_run: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      late_flex_notice_run: {
        Args: { p_occurrence_id: string; p_on: boolean }
        Returns: string
      }
      late_flex_running_run: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      late_flex_words: { Args: { p_items: string[] }; Returns: string }
      location_address_line: {
        Args: { p_location_id: string }
        Returns: string
      }
      location_directions_url: {
        Args: { p_location_id: string }
        Returns: string
      }
      mark_assignment_confirmed: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      mark_instructor_notifications_read: {
        Args: { p_instructor_id: string }
        Returns: number
      }
      mark_membership_paid: {
        Args: {
          p_amount_cents: number
          p_membership_id: string
          p_method?: string
        }
        Returns: Json
      }
      mark_no_show_run: {
        Args: { p_booking_id: string; p_by: string }
        Returns: undefined
      }
      mark_order_collected: { Args: { p_order_id: string }; Returns: Json }
      mark_present: { Args: { p_booking_id: string }; Returns: Json }
      mark_series_confirmed: { Args: { p_series_id: string }; Returns: Json }
      mark_stripe_stub_done: { Args: { p_studio_id: string }; Returns: boolean }
      mark_task_contacted: { Args: { p_task_id: string }; Returns: Json }
      marketing_apply_signup_run: {
        Args: { p_member_id: string; p_source: string; p_user_id: string }
        Returns: undefined
      }
      mask_email: { Args: { p: string }; Returns: string }
      member_activity: {
        Args: { p_from: string; p_member_id: string; p_to: string }
        Returns: {
          amount_cents: number
          at: string
          balance_after: number
          booking_id: string
          credit_delta: number
          credits_left_after: number
          currency: string
          detail: string
          due_cents: number
          instructor_first: string
          is_free_first: boolean
          is_paid: boolean
          kind: string
          membership_id: string
          occurrence_id: string
          occurrence_start: string
          payment_method: string
          payment_source: string
          plan_classes: number
          plan_name: string
          plan_valid_to: string
          recorded_by_name: string
          title: string
          unused_credits: number
        }[]
      }
      member_announcements: { Args: { p_studio_id: string }; Returns: Json }
      member_answer_marketing: {
        Args: { p_on: boolean; p_source?: string; p_studio_id: string }
        Returns: boolean
      }
      member_app_domain: { Args: never; Returns: string }
      member_ask_marketing_run: {
        Args: { p_member_id: string }
        Returns: boolean
      }
      member_book_list: {
        Args: {
          p_from: string
          p_member_id: string
          p_studio_id: string
          p_to: string
          p_week_end: string
          p_week_from: string
          p_week_start: string
          p_week_to: string
        }
        Returns: Json
      }
      member_booking_window_days: {
        Args: { p_member_id: string }
        Returns: number
      }
      member_bootstrap: {
        Args: { p_slug: string }
        Returns: {
          accent_color: string
          ask_marketing: boolean
          avatar_path: string
          billing_locked: boolean
          billing_status: Database["public"]["Enums"]["platform_status"]
          booking_cutoff_minutes: number
          booking_window_days: number
          can_invite_guest: boolean
          cancellation_cutoff_minutes: number
          checkin_closes_minutes_after: number
          checkin_opens_minutes_before: number
          country: string
          creator_open: boolean
          creator_shell: string
          currency: string
          current_streak: number
          desk_pay_available: boolean
          fee_waived: boolean
          first_name: string
          free_first_core_only: boolean
          free_first_reservation_fee_cents: number
          gift_credit_cents: number
          gift_enabled: boolean
          guarantees_enabled: boolean
          guest_passes_enabled: boolean
          has_creator: boolean
          has_payment_provider: boolean
          has_phone: boolean
          has_unread_studio_message: boolean
          how_to_buy: string
          last_name: string
          lifetime_visits: number
          logo_url: string
          member_id: string
          messages_enabled: boolean
          open_offers: number
          payee_notice_name: string
          preferred_name: string
          private_lead_time_hours: number
          private_pack_credits: number
          private_sessions_enabled: boolean
          reservation_credit_cents: number
          status: Database["public"]["Enums"]["member_status"]
          studio_contact_email: string
          studio_id: string
          studio_name: string
          studio_timezone: string
          theme_preset: Database["public"]["Enums"]["theme_preset"]
          time_format: string
          trial_used: boolean
          waitlist_enabled: boolean
          waiver_needed: boolean
          xendit_enabled: boolean
        }[]
      }
      member_challenge_detail: {
        Args: { p_challenge_id: string }
        Returns: Json
      }
      member_challenges: { Args: { p_studio_id: string }; Returns: Json }
      member_checkin_code: {
        Args: never
        Returns: {
          code: string
          member_name: string
          seconds_left: number
        }[]
      }
      member_chip: {
        Args: {
          p_book_by?: string
          p_committed: boolean
          p_min: number
          p_paid: number
          p_reached: boolean
          p_spots: number
          p_tier: string
        }
        Returns: Json
      }
      member_class_ics: { Args: { p_occurrence_id: string }; Returns: string }
      member_class_sheet: { Args: { p_occurrence_id: string }; Returns: Json }
      member_coaches: {
        Args: { p_studio_id: string }
        Returns: {
          avatar_url: string
          bio: string
          certifications: Json
          display_name: string
          first_name: string
          id: string
        }[]
      }
      member_coverage_window: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: Json
      }
      member_covers_occurrence: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      member_creator_open_run: {
        Args: { p_member_id: string }
        Returns: boolean
      }
      member_creator_shell_run: {
        Args: { p_member_id: string }
        Returns: string
      }
      member_duplicates: { Args: { p_member_id: string }; Returns: Json }
      member_first_class: {
        Args: { p_member_id: string }
        Returns: {
          attended_at: string
          instructor_id: string
          occurrence_id: string
        }[]
      }
      member_first_class_offer: { Args: { p_member_id: string }; Returns: Json }
      member_first_class_run: {
        Args: { p_member_id: string }
        Returns: {
          attended_at: string
          instructor_id: string
          occurrence_id: string
        }[]
      }
      member_flex_states: {
        Args: {
          p_from: string
          p_occurrence_id?: string
          p_studio_id: string
          p_to: string
        }
        Returns: {
          book_by: string
          committed: boolean
          min_bookings: number
          occurrence_id: string
          paid_count: number
          reached_minimum: boolean
        }[]
      }
      member_friend_invites: { Args: { p_member_id: string }; Returns: Json }
      member_goal_progress: { Args: { p_goal_id: string }; Returns: Json }
      member_has_had_free: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: boolean
      }
      member_health: { Args: { p_member_id: string }; Returns: Json }
      member_invite_preview: {
        Args: { p_token: string }
        Returns: {
          email: string
          first_name: string
          studio_name: string
          studio_slug: string
          valid: boolean
        }[]
      }
      member_invite_status: {
        Args: { p_studio_id: string }
        Returns: {
          expires_at: string
          full_name: string
          invited_at: string
          m_email: string
          m_id: string
          state: string
        }[]
      }
      member_is_creator_only: {
        Args: { p_member_id: string }
        Returns: boolean
      }
      member_is_staff_login: { Args: { p_member_id: string }; Returns: boolean }
      member_link_flags_run: {
        Args: { p_studio_id: string }
        Returns: {
          attended_30d: boolean
          can_book: boolean
          health_band: string
          id: string
          joined_month: boolean
          never_invited: boolean
          past_due: boolean
          payment_failed: boolean
        }[]
      }
      member_live_plans: {
        Args: { p_member_id: string }
        Returns: {
          auto_renew: boolean
          billing_interval: string
          complimentary: boolean
          created_at: string
          credits_remaining: number
          currency: string
          expires_on: string
          freeze_end: string
          frozen: boolean
          membership_id: string
          plan_id: string
          plan_name: string
          plan_type: Database["public"]["Enums"]["plan_type"]
          position: number
          price_cents: number
          renews_on: string
          status: Database["public"]["Enums"]["membership_status"]
          unlimited: boolean
          usable: boolean
          used_first: boolean
        }[]
      }
      member_merge_trace: { Args: { p_member_id: string }; Returns: Json }
      member_messages: { Args: { p_studio_id: string }; Returns: Json }
      member_milestones: { Args: { p_studio_id: string }; Returns: Json }
      member_next_class_day: {
        Args: { p_from?: string; p_studio_id: string }
        Returns: Json
      }
      member_orders: { Args: never; Returns: Json }
      member_peak_slots: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: {
          allowance: number
          is_peak: boolean
          occurrence_id: string
          period_end: string
          period_start: string
          remaining: number
        }[]
      }
      member_pending_bookings: {
        Args: { p_studio_id: string }
        Returns: {
          booking_id: string
          hold_until: string
          occurrence_id: string
          pending_until: string
          status: string
        }[]
      }
      member_plan_change: {
        Args: { p_action: string; p_args?: Json; p_membership_id: string }
        Returns: Json
      }
      member_plan_change_options: {
        Args: { p_member_id: string }
        Returns: Json
      }
      member_plan_overview: {
        Args: { p_studio_id: string }
        Returns: {
          complimentary: boolean
          creator_only: boolean
          credits_remaining: number
          current_plan_name: string
          desk_pay_blocked: boolean
          email: string
          expires_on: string
          first_name: string
          free_stage: string
          had_free_class: boolean
          has_ever_paid: boolean
          has_unpaid_booking: boolean
          health_band: string
          health_reason: string
          id: string
          joined_on: string
          last_name: string
          last_visit_at: string
          lifetime_visits: number
          membership_id: string
          membership_status: string
          plan_state: string
          plan_type: string
          reservation_credit_cents: number
          reservation_fee_waived: boolean
          status: string
          user_id: string
        }[]
      }
      member_portal_url: {
        Args: { p_path: string; p_studio_id: string }
        Returns: string
      }
      member_reservation_dues: {
        Args: { p_studio_id: string }
        Returns: {
          booking_id: string
          class_name: string
          fee_cents: number
          occurrence_id: string
          starts_at: string
        }[]
      }
      member_reservation_fees: {
        Args: { p_member_id: string }
        Returns: {
          class_name: string
          currency: string
          fee_cents: number
          method: string
          occurrence_start: string
          paid_at: string
          payment_id: string
          reference: string
          state: string
          state_at: string
        }[]
      }
      member_sees_ai_drafts: { Args: never; Returns: boolean }
      member_send_message: {
        Args: {
          p_attachment_bytes?: number
          p_attachment_mime?: string
          p_attachment_name?: string
          p_attachment_path?: string
          p_body: string
          p_studio_id: string
        }
        Returns: Json
      }
      member_set_marketing: { Args: { p_on: boolean }; Returns: undefined }
      member_set_phone: {
        Args: { p_member_id: string; p_phone: string }
        Returns: Json
      }
      member_set_push_offers: { Args: { p_on: boolean }; Returns: undefined }
      member_shop: { Args: { p_studio_id: string }; Returns: Json }
      member_snapshot: { Args: { p_member_id: string }; Returns: Json }
      member_suspension: { Args: { p_member_id: string }; Returns: Json }
      member_waiver_current: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: boolean
      }
      member_wallet: { Args: { p_studio_id: string }; Returns: Json }
      members_export: {
        Args: {
          p_filter?: string
          p_search?: string
          p_sort?: string
          p_studio_id: string
        }
        Returns: Json
      }
      members_list: {
        Args: {
          p_filter?: string
          p_page?: number
          p_search?: string
          p_sort?: string
          p_studio_id: string
        }
        Returns: Json
      }
      membership_frozen_now: {
        Args: { p_membership_id: string }
        Returns: boolean
      }
      memberships_due: {
        Args: { p_studio_id: string; p_within_days?: number }
        Returns: Json
      }
      merge_members: {
        Args: { p_keep: string; p_remove: string }
        Returns: Json
      }
      merge_preview: {
        Args: { p_keep: string; p_remove: string }
        Returns: Json
      }
      message_draft_for: { Args: { p_member_id: string }; Returns: Json }
      message_gap_phrase: { Args: { p_days: number }; Returns: string }
      message_paragraphs_html: { Args: { p_text: string }; Returns: string }
      milestone_visit_targets: { Args: never; Returns: number[] }
      mint_calendar_feed: {
        Args: { p_kind: string; p_studio_id: string }
        Returns: string
      }
      mname: { Args: { p_member: string }; Returns: string }
      money_txt: {
        Args: { p_cents: number; p_currency: string }
        Returns: string
      }
      month_coaches_pending: {
        Args: { p_at: string; p_studio_id: string }
        Returns: boolean
      }
      month_publication_facts: {
        Args: { p_month: string; p_studio_id: string }
        Returns: Json
      }
      month_published: {
        Args: { p_at: string; p_studio_id: string }
        Returns: boolean
      }
      month_roster_lines: {
        Args: { p_month: string; p_studio_id: string }
        Returns: {
          display_name: string
          instructor_id: string
          lines: string
          lines_html: string
          n: number
        }[]
      }
      move_booking: {
        Args: { p_booking_id: string; p_target_occurrence_id: string }
        Returns: Json
      }
      move_booking_here: {
        Args: { p_booking: string; p_target: string }
        Returns: Json
      }
      move_occurrence: {
        Args: {
          p_clear_instructor?: boolean
          p_confirm?: boolean
          p_ends_at?: string
          p_instructor_id?: string
          p_occurrence_id: string
          p_room_id?: string
          p_starts_at?: string
        }
        Returns: Json
      }
      my_auto_renew: { Args: { p_studio_id: string }; Returns: Json }
      my_coach_wrapped: { Args: { p_studio_id: string }; Returns: Json }
      my_coach_wrapped_extras: {
        Args: { p_next_occurrence_id?: string; p_studio_id: string }
        Returns: Json
      }
      my_coach_wrapped_home: { Args: { p_studio_id: string }; Returns: Json }
      my_desk_payments: {
        Args: never
        Returns: {
          amount_cents: number
          currency: string
          kind: string
          member_name: string
          method: string
          paid_at: string
          reference: string
        }[]
      }
      my_first_class_offer: { Args: { p_studio_id: string }; Returns: Json }
      my_friend_invite: { Args: { p_studio_id: string }; Returns: Json }
      my_guest_plans: { Args: { p_studio_id: string }; Returns: Json }
      my_instructor: { Args: never; Returns: Json }
      my_month_roster: {
        Args: { p_instructor_id: string; p_month: string }
        Returns: Json
      }
      my_private_credits: {
        Args: { p_studio_id: string }
        Returns: {
          credits: number
          expires_on: string
          people: number
          type_id: string
          type_name: string
        }[]
      }
      my_push_state: { Args: { p_slug: string }; Returns: Json }
      my_wrapped: { Args: { p_studio_id: string }; Returns: Json }
      my_wrapped_extras: { Args: { p_studio_id: string }; Returns: Json }
      my_wrapped_home: { Args: { p_studio_id: string }; Returns: Json }
      my_wrapped_open: { Args: { p_studio_id: string }; Returns: Json }
      my_wrapped_selling: { Args: { p_studio_id: string }; Returns: Json }
      name_last_part: { Args: { p: string }; Returns: string }
      narrative_answer_run: {
        Args: { p_content: string; p_kind: string }
        Returns: Json
      }
      narrative_covers_days: { Args: { p_facts: Json }; Returns: number }
      narrative_numbers: { Args: { p_text: string }; Returns: string[] }
      narrative_offending_number: {
        Args: { p_allowed: string[]; p_text: string }
        Returns: string
      }
      narrative_prompt: { Args: { p_kind: string }; Returns: string }
      next_class_day: {
        Args: { p_from?: string; p_studio_id: string }
        Returns: Json
      }
      next_open_pay_period: {
        Args: { p_studio_id: string }
        Returns: {
          closed_at: string | null
          closed_by: string | null
          created_at: string
          ends_on: string
          id: string
          is_demo: boolean
          starts_on: string
          status: Database["public"]["Enums"]["pay_period_status"]
          studio_id: string
        }
        SetofOptions: {
          from: "*"
          to: "pay_periods"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      normalise_name: { Args: { p: string }; Returns: string }
      normalise_phone: {
        Args: { p_country: string; p_phone: string }
        Returns: string
      }
      normalize_email_key: { Args: { p_email: string }; Returns: string }
      notification_api_key: { Args: never; Returns: string }
      notification_envelope_domain: {
        Args: { p_template: string }
        Returns: string
      }
      notification_ics: { Args: { p_notification_id: string }; Returns: string }
      notification_setting: { Args: { p_key: string }; Returns: string }
      notification_wanted: {
        Args: { p_member_id: string; p_template: string }
        Returns: boolean
      }
      notify_open_shifts: { Args: never; Returns: Json }
      occurrence_claim_tier: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      occurrence_empty_run: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_flex_state_run: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      occurrence_free_seat_states: {
        Args: { p_occurrence_id: string }
        Returns: {
          booking_id: string
          currency: string
          deadline_at: string
          deadline_label: string
          fee_cents: number
          state: string
        }[]
      }
      occurrence_guarantee: {
        Args: { p_occurrence_id: string }
        Returns: {
          cutoff_at: string
          cutoff_shape: string
          minimum: number
          tier: Database["public"]["Enums"]["guarantee_tier"]
        }[]
      }
      occurrence_guarantee_run: {
        Args: { p_occurrence_id: string }
        Returns: {
          cutoff_at: string
          cutoff_shape: string
          minimum: number
          tier: Database["public"]["Enums"]["guarantee_tier"]
        }[]
      }
      occurrence_holds: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: {
          held: number
          occurrence_id: string
        }[]
      }
      occurrence_is_adjacent: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_is_adjacent_run: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_is_peak: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_member_paid_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      occurrence_member_visible_run: {
        Args: { p_member_id?: string; p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_outside_hours: {
        Args: { p_starts_at: string; p_studio_id: string }
        Returns: boolean
      }
      occurrence_paid_count_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      occurrence_published: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      occurrence_seats_held: {
        Args: { p_exclude_member?: string; p_occurrence_id: string }
        Returns: number
      }
      occurrence_seats_taken: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      offer_waitlist_seat: {
        Args: { p_occurrence_id: string }
        Returns: boolean
      }
      open_shift: {
        Args: { p_occurrence_id: string; p_reason: string }
        Returns: Json
      }
      owner_action_add_run: {
        Args: {
          p_choice: Json
          p_due: string
          p_effort: string
          p_idea: boolean
          p_review: Database["public"]["Tables"]["owner_reviews"]["Row"]
          p_steps: Json
          p_title: string
          p_why: string
          p_words: string
        }
        Returns: string
      }
      owner_action_close_run: {
        Args: { p_by: string; p_how: string; p_id: string; p_now?: string }
        Returns: undefined
      }
      owner_action_drafted: {
        Args: { p_campaign_id?: string; p_draft: Json; p_id: string }
        Returns: undefined
      }
      owner_action_get: { Args: { p_id: string }; Returns: Json }
      owner_action_offer: { Args: { p_id: string }; Returns: Json }
      owner_action_set: {
        Args: { p_id: string; p_reason?: string; p_to: string }
        Returns: Json
      }
      owner_actions_list: { Args: { p_studio_id: string }; Returns: Json }
      owner_actions_settle_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: undefined
      }
      owner_alike_run: { Args: { p_a: string; p_b: string }; Returns: boolean }
      owner_answer_run: { Args: { p_content: string }; Returns: Json }
      owner_buys_run: {
        Args: { p_now: string; p_studio_id: string }
        Returns: {
          at: string
          cents: number
          day: string
          member_id: string
        }[]
      }
      owner_chart_facts_run: {
        Args: { p_now: string; p_studio_id: string }
        Returns: Json
      }
      owner_chart_notes_list: { Args: { p_studio_id: string }; Returns: Json }
      owner_choices_run: {
        Args: { p_now: string; p_studio_id: string }
        Returns: Json
      }
      owner_deciding_block_run: {
        Args: { p_now: string; p_studio: string }
        Returns: Json
      }
      owner_fill_run: {
        Args: {
          p_review: Database["public"]["Tables"]["owner_reviews"]["Row"]
          p_upto: number
        }
        Returns: number
      }
      owner_gain_text: {
        Args: { p_cur: string; p_high: number; p_low: number }
        Returns: string
      }
      owner_may_offer_run: {
        Args: {
          p_key: string
          p_mid: number
          p_studio_id: string
          p_today: string
        }
        Returns: boolean
      }
      owner_metric_run: {
        Args: {
          p_metric: Json
          p_now: string
          p_studio_id: string
          p_weeks: string[]
        }
        Returns: Json
      }
      owner_monday_block_run: {
        Args: { p_studio_id: string; p_today: string }
        Returns: Json
      }
      owner_move_weeks_run: {
        Args: {
          p_a: Json
          p_b: Json
          p_core: boolean
          p_kind: string
          p_studio_id: string
          p_today: string
        }
        Returns: number[]
      }
      owner_notes_apply_run: {
        Args: { p_answer: Json; p_id: string }
        Returns: number
      }
      owner_notes_prompt: { Args: never; Returns: string }
      owner_notes_send_run: {
        Args: { p_id: string; p_now?: string }
        Returns: string
      }
      owner_offer_run: {
        Args: { p_audience: string; p_now?: string; p_studio_id: string }
        Returns: Json
      }
      owner_overview: {
        Args: { p_all?: boolean; p_studio_id: string }
        Returns: Json
      }
      owner_overview_run: {
        Args: { p_all?: boolean; p_now: string; p_studio_id: string }
        Returns: Json
      }
      owner_people_run: {
        Args: { p_now: string; p_studio_id: string }
        Returns: {
          first_buy_cents: number
          first_buy_on: string
          first_free: boolean
          first_on: string
          has_plan: boolean
          last_on: string
          mailable: boolean
          member_id: string
        }[]
      }
      owner_review_apply_run: {
        Args: { p_answer: Json; p_id: string }
        Returns: number
      }
      owner_review_input_run: {
        Args: { p_review: Database["public"]["Tables"]["owner_reviews"]["Row"] }
        Returns: Json
      }
      owner_review_prompt: { Args: never; Returns: string }
      owner_review_refresh: { Args: { p_studio_id: string }; Returns: Json }
      owner_review_schema: { Args: never; Returns: Json }
      owner_review_send_run: { Args: { p_id: string }; Returns: string }
      owner_review_start_run: {
        Args: {
          p_by?: string
          p_now?: string
          p_source: string
          p_studio_id: string
        }
        Returns: Json
      }
      owner_reviews_collect_run: { Args: never; Returns: number }
      owner_round_run: { Args: { p_cents: number }; Returns: number }
      owner_title_run: {
        Args: { p_nums: Json; p_text: string }
        Returns: {
          words: string
        }[]
      }
      owner_today_block_run: {
        Args: { p_date: string; p_now?: string; p_studio: string }
        Returns: Json
      }
      owner_weeks_run: {
        Args: {
          p_dir: number
          p_from: string
          p_n: number
          p_studio_id: string
        }
        Returns: string[]
      }
      owner_words_run: {
        Args: { p_nums: Json; p_text: string }
        Returns: {
          bad: boolean
          removed: string[]
          words: string
        }[]
      }
      pay_check_items: { Args: { p_period_id: string }; Returns: Json }
      pay_did_not_teach: {
        Args: { p_note: string; p_occurrence_id: string }
        Returns: Json
      }
      pay_line_facts_run: {
        Args: { p_from?: string; p_studio_id: string }
        Returns: {
          amount_cents: number
          at: string
          bucket: string
          instructor_id: string
          is_class: boolean
          line_id: string
          month: string
          period_id: string
          taught: boolean
        }[]
      }
      pay_line_review_run: { Args: { p_line_id: string }; Returns: Json }
      pay_line_state_run: { Args: { p_record_id: string }; Returns: string }
      pay_overview: { Args: { p_studio_id: string }; Returns: Json }
      pay_overview_run: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: Json
      }
      pay_period_export: { Args: { p_period_id: string }; Returns: Json }
      pay_period_history: {
        Args: { p_period_id: string }
        Returns: {
          at: string
          line: string
        }[]
      }
      pay_period_totals: { Args: { p_period_id: string }; Returns: Json }
      pay_settle_on: {
        Args: { p_dow: number; p_ends_on: string; p_offset_days: number }
        Returns: string
      }
      pay_statement: {
        Args: { p_instructor_id: string; p_period_id: string }
        Returns: Json
      }
      pay_taught_by: {
        Args: { p_instructor_id: string; p_occurrence_id: string }
        Returns: Json
      }
      payment_method_begin: { Args: { p_studio_id: string }; Returns: string }
      payment_method_remove: { Args: { p_studio_id: string }; Returns: Json }
      payment_method_return_apply: {
        Args: {
          p_brand: string
          p_channel: string
          p_last4: string
          p_purchase_id: string
          p_session_status: string
          p_token_id: string
        }
        Returns: Json
      }
      peak_allowance_report: {
        Args: { p_days?: number; p_studio_id: string }
        Returns: Json
      }
      peak_allowance_state: {
        Args: { p_for_date: string; p_membership_id: string }
        Returns: Json
      }
      plan_buy_begin: {
        Args: {
          p_buyer_email?: string
          p_buyer_name?: string
          p_buyer_phone?: string
          p_code?: string
          p_plan_id: string
          p_preview?: boolean
          p_studio_id: string
        }
        Returns: {
          account_exists: boolean
          amount_cents: number
          apple_pay_verified: boolean
          code: string
          code_applied: boolean
          code_message: string
          currency: string
          discount_cents: number
          list_cents: number
          plan_name: string
          purchase_id: string
          secret_key_ciphertext: string
          test_mode: boolean
        }[]
      }
      plan_card_detail: { Args: { p_plan_id: string }; Returns: string }
      plan_change_cancel_bookings_run: {
        Args: { p_from: string; p_membership_id: string; p_to: string }
        Returns: number
      }
      plan_change_eligible: {
        Args: { p_membership_id: string }
        Returns: boolean
      }
      plan_change_run: {
        Args: {
          p_action: string
          p_actor: string
          p_args: Json
          p_membership_id: string
        }
        Returns: Json
      }
      plan_change_shift_period_run: {
        Args: { p_days: number; p_membership_id: string }
        Returns: undefined
      }
      plan_change_sweep_run: { Args: never; Returns: Json }
      plan_guest_email_payload: {
        Args: { p_purchase_id: string }
        Returns: Json
      }
      plan_guest_intro_ok: {
        Args: { p_member_id: string; p_plan_id: string }
        Returns: boolean
      }
      plan_is_intro_offer: { Args: { p_plan_id: string }; Returns: boolean }
      plan_paid_line: {
        Args: {
          p_amount: number
          p_code: string
          p_credit: number
          p_currency: string
          p_discount: number
          p_list: number
          p_method: string
          p_provider: string
          p_source: string
        }
        Returns: string
      }
      plan_period_end: {
        Args: { p_from: string; p_plan_id: string }
        Returns: string
      }
      plan_price_now: {
        Args: { p_at?: string; p_plan_id: string }
        Returns: Json
      }
      plan_price_now_run: {
        Args: { p_at?: string; p_plan_id: string }
        Returns: Json
      }
      plan_prices_now: { Args: { p_studio_id: string }; Returns: Json }
      plan_purchase_activate_run: {
        Args: { p_member_id: string; p_purchase_id: string }
        Returns: Json
      }
      plan_rescue_kind: { Args: { p_plan_id: string }; Returns: string }
      plan_sale_refusal_run: { Args: { p_plan_id: string }; Returns: string }
      plan_seats: {
        Args: { p_studio_id: string }
        Returns: {
          cap: number
          is_full: boolean
          is_over: boolean
          on_limit_reached: string
          plan_id: string
          remaining: number
          show_remaining: boolean
          taken: number
        }[]
      }
      plan_seats_taken: { Args: { p_plan_id: string }; Returns: number }
      plan_sold_count_run: { Args: { p_plan_id: string }; Returns: number }
      plan_sold_out_run: { Args: { p_plan_id: string }; Returns: boolean }
      plan_sold_states: {
        Args: { p_studio_id: string }
        Returns: {
          max_sold: number
          plan_id: string
          sold: number
          sold_out: boolean
        }[]
      }
      plans_ending: { Args: { p_studio_id: string }; Returns: Json }
      post_edit_run_allowed: { Args: { p_studio_id: string }; Returns: Json }
      preview_template: {
        Args: {
          p_body: string
          p_key: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      private_book: {
        Args: {
          p_code?: string
          p_companions?: Json
          p_instructor_id: string
          p_pay_mode?: string
          p_starts_at: string
          p_type_id: string
        }
        Returns: Json
      }
      private_book_desk: {
        Args: {
          p_companions?: Json
          p_instructor_id: string
          p_member_id: string
          p_method?: string
          p_reference?: string
          p_starts_at: string
          p_type_id: string
        }
        Returns: Json
      }
      private_book_run: {
        Args: {
          p_code?: string
          p_companions: Json
          p_instructor_id: string
          p_member_id: string
          p_method?: string
          p_mode: string
          p_reference?: string
          p_starts_at: string
          p_type_id: string
        }
        Returns: Json
      }
      private_cancel: { Args: { p_occurrence_id: string }; Returns: Json }
      private_confirm_run: {
        Args: { p_occurrence_id: string }
        Returns: undefined
      }
      private_guard_booker: {
        Args: { p_occurrence_id: string }
        Returns: {
          assigned_by: string | null
          assignment_confirmed_at: string | null
          assignment_confirmed_by: string | null
          assignment_requested_at: string | null
          attendance_finalised_at: string | null
          booked_at_cutoff: number | null
          booked_at_start: number | null
          booked_count: number
          cancellation_cause:
            | Database["public"]["Enums"]["cancellation_cause"]
            | null
          cancellation_pays: boolean | null
          cancellation_reason: string | null
          cancelled_at: string | null
          capacity: number
          class_type_id: string | null
          committed_at: string | null
          core_min_bookings: number | null
          core_reached_minimum_at: string | null
          created_at: string
          creator_campaign_id: string | null
          creator_tier_saved: Json | null
          day_tier_saved: Json | null
          description: string | null
          ends_at: string
          flex: boolean
          flex_reached_minimum_at: string | null
          free_first_override: string | null
          guarantee_tier: Database["public"]["Enums"]["guarantee_tier"] | null
          held_open_anchor_id: string | null
          held_open_until: string | null
          hidden_from_members: boolean
          id: string
          instructor_checked_in_at: string | null
          instructor_checked_in_by: string | null
          instructor_confirmed_at: string | null
          instructor_id: string | null
          instructor_notes: string | null
          is_demo: boolean
          is_exception: boolean
          is_private: boolean
          location_id: string
          minimum_bookings: number | null
          name: string
          private_type_id: string | null
          reopened_at: string | null
          replaces_occurrence_id: string | null
          room_id: string | null
          series_id: string | null
          series_slot_at: string | null
          shift_alert_sent_at: string | null
          shift_opened_at: string | null
          staffing: Database["public"]["Enums"]["staffing_state"]
          starts_at: string
          status: Database["public"]["Enums"]["occurrence_status"]
          studio_id: string
          substitute_for: string | null
          unrecorded_resolved_at: string | null
          unrecorded_resolved_by: string | null
          unrecorded_resolved_choice: string | null
          updated_at: string
          waitlist_count: number
        }
        SetofOptions: {
          from: "*"
          to: "class_occurrences"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      private_move: {
        Args: { p_new_start: string; p_occurrence_id: string }
        Returns: Json
      }
      private_pack_consume: {
        Args: { p_member_id: string; p_studio_id: string; p_type_id: string }
        Returns: string
      }
      private_refund_run: {
        Args: { p_occurrence_id: string }
        Returns: undefined
      }
      private_release_run: {
        Args: { p_occurrence_id: string }
        Returns: undefined
      }
      private_replace_ok: {
        Args: { p_occurrence_id: string; p_starts_at: string }
        Returns: boolean
      }
      private_session_types_for: {
        Args: { p_studio_id: string }
        Returns: {
          coach_pay_cents: number
          duration_min: number
          id: string
          name: string
          people: number
          price_cents: number
        }[]
      }
      private_slots: {
        Args: {
          p_from: string
          p_instructor_id: string
          p_studio_id: string
          p_to: string
          p_type_id: string
        }
        Returns: {
          coach_ids: string[]
          ends_at: string
          replaces_occurrence_id: string
          room_id: string
          starts_at: string
        }[]
      }
      private_studio_cancel: {
        Args: { p_occurrence_id: string; p_reason?: string }
        Returns: Json
      }
      private_type_save: {
        Args: {
          p_coach_pay_cents: number
          p_duration_min: number
          p_id: string
          p_name: string
          p_people: number
          p_price_cents: number
          p_studio_id: string
        }
        Returns: Json
      }
      private_type_toggle: {
        Args: { p_active: boolean; p_id: string }
        Returns: Json
      }
      product_low_stock: {
        Args: { p_studio_id: string }
        Returns: {
          name: string
          product_id: string
          stock: number
          threshold: number
        }[]
      }
      promo_price_reader: { Args: { p_studio_id: string }; Returns: boolean }
      promo_sale_cents: {
        Args: { p_list_cents: number; p_pct: number }
        Returns: number
      }
      promotion_archive: { Args: { p_promotion_id: string }; Returns: Json }
      promotion_bounds: {
        Args: { p_promotion_id: string }
        Returns: {
          end_at: string
          start_at: string
        }[]
      }
      promotion_end_now: { Args: { p_promotion_id: string }; Returns: Json }
      promotion_save: {
        Args: {
          p_ends_on: string
          p_name: string
          p_pct: number
          p_plan_ids: string[]
          p_promotion_id: string
          p_starts_on: string
          p_studio_id: string
        }
        Returns: Json
      }
      promotions_list: {
        Args: { p_include_archived?: boolean; p_studio_id: string }
        Returns: Json
      }
      provision_studio: {
        Args: {
          p_country: string
          p_currency: string
          p_name: string
          p_owner_email: string
          p_slug: string
          p_timezone: string
          p_valid_days?: number
        }
        Returns: Database["public"]["CompositeTypes"]["provision_result"]
        SetofOptions: {
          from: "*"
          to: "provision_result"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      prune_cron_history: {
        Args: { p_batch?: number; p_keep_days?: number; p_max_batches?: number }
        Returns: number
      }
      public_schedule: {
        Args: { p_days?: number; p_slug: string }
        Returns: Json
      }
      public_schedule_alarm_record_run: {
        Args: {
          p_error: string
          p_mode: string
          p_ms: number
          p_now?: string
          p_ok: boolean
          p_studio_id: string
        }
        Returns: Json
      }
      public_schedule_checks_recent: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      public_schedule_rebuild_run: {
        Args: { p_slug: string }
        Returns: boolean
      }
      publication_enabled: { Args: { p_studio_id: string }; Returns: boolean }
      publish_announcement: {
        Args: { p_id: string; p_notify?: boolean }
        Returns: Json
      }
      publish_challenge: { Args: { p_challenge_id: string }; Returns: string }
      publish_month: {
        Args: { p_month: string; p_open_early?: boolean; p_studio_id: string }
        Returns: Json
      }
      publish_month_preview: {
        Args: { p_month: string; p_studio_id: string }
        Returns: Json
      }
      purge_demo_data: {
        Args: { p_confirm?: boolean; p_studio_id: string }
        Returns: Json
      }
      push_broadcast_audience_label_run: {
        Args: { p_audience: Json; p_studio_id: string }
        Returns: string
      }
      push_broadcast_audience_run: {
        Args: { p_audience: Json; p_studio_id: string }
        Returns: {
          member_id: string
          user_id: string
        }[]
      }
      push_broadcast_cancel: {
        Args: { p_broadcast_id: string }
        Returns: undefined
      }
      push_broadcast_fire_run: {
        Args: { p_broadcast_id: string }
        Returns: Json
      }
      push_broadcast_history: {
        Args: { p_studio_id: string }
        Returns: {
          audience: Json
          audience_label: string
          body: string
          created_at: string
          delivered: number
          failed: number
          id: string
          link_kind: string
          link_plan_id: string
          link_url: string
          quiet_shifted: boolean
          scheduled_count: number
          send_at: string
          sent: number
          skipped: number
          status: string
          tapped: number
          title: string
        }[]
      }
      push_broadcast_link_run: {
        Args: { p_kind: string; p_studio_id: string; p_value: string }
        Returns: Json
      }
      push_broadcast_preview: {
        Args: { p_audience: Json; p_send_at?: string; p_studio_id: string }
        Returns: Json
      }
      push_broadcast_send: {
        Args: {
          p_audience: Json
          p_body: string
          p_link_kind: string
          p_link_value: string
          p_send_at?: string
          p_studio_id: string
          p_title: string
        }
        Returns: Json
      }
      push_broadcast_tap: {
        Args: { p_broadcast_id: string }
        Returns: undefined
      }
      push_dispatch_key: { Args: { p_studio_id: string }; Returns: string }
      push_enqueue_run: {
        Args: {
          p_dedupe: string
          p_member_id: string
          p_notification_id: string
          p_payload: Json
          p_scheduled_for: string
          p_studio_id: string
          p_template: string
          p_user_id: string
        }
        Returns: undefined
      }
      push_quiet_shift: {
        Args: { p_at: string; p_tz: string }
        Returns: string
      }
      push_sign: {
        Args: { p_body: string; p_key_hex: string; p_ts: number }
        Returns: string
      }
      push_status: { Args: { p_studio_id: string }; Returns: Json }
      push_templates: { Args: never; Returns: string[] }
      push_test_send: { Args: { p_studio_id: string }; Returns: number }
      queue_all_credit_expiries: { Args: never; Returns: Json }
      queue_assignment_request: {
        Args: { p_occurrence_id: string }
        Returns: undefined
      }
      queue_availability_reminder_run: {
        Args: {
          p_instructor_id: string
          p_period: string
          p_send_at?: string
          p_studio_id: string
          p_today: string
        }
        Returns: string
      }
      queue_availability_reminders: {
        Args: { p_studio_id: string }
        Returns: number
      }
      queue_availability_reminders_at: {
        Args: { p_now: string; p_studio_id: string }
        Returns: number
      }
      queue_booking_notifications: {
        Args: { p_booking_id: string }
        Returns: number
      }
      queue_booking_reminder_run: {
        Args: { p_booking_id: string }
        Returns: number
      }
      queue_challenge_completed: {
        Args: { p_participant_id: string }
        Returns: number
      }
      queue_challenge_ending_soon: {
        Args: { p_participant_id: string }
        Returns: number
      }
      queue_challenge_joined: {
        Args: { p_participant_id: string }
        Returns: number
      }
      queue_challenge_milestone: {
        Args: { p_participant_id: string }
        Returns: number
      }
      queue_challenge_opening: {
        Args: { p_challenge_id: string }
        Returns: number
      }
      queue_class_moved: {
        Args: { p_occurrence_id: string; p_old_starts_at: string }
        Returns: number
      }
      queue_credit_expiries: { Args: { p_studio_id: string }; Returns: number }
      queue_dashboard_narrative: {
        Args: {
          p_for_date?: string
          p_kind: string
          p_studio_id: string
          p_subject_id?: string
        }
        Returns: string
      }
      queue_instructor_assigned: {
        Args: { p_occurrence_id: string }
        Returns: string
      }
      queue_instructor_booking_alert: {
        Args: { p_gained: number; p_lost: number; p_occurrence_id: string }
        Returns: undefined
      }
      queue_milestone: {
        Args: { p_body: string; p_member_id: string; p_name: string }
        Returns: number
      }
      queue_notification: {
        Args: {
          p_dedupe_key: string
          p_member_id: string
          p_payload: Json
          p_scheduled_for?: string
          p_studio_id: string
          p_template_key: string
        }
        Returns: string
      }
      queue_occurrence_cancelled: {
        Args: {
          p_cause?: Database["public"]["Enums"]["cancellation_cause"]
          p_occurrence_id: string
        }
        Returns: number
      }
      queue_payment_failed: {
        Args: { p_membership_id: string }
        Returns: number
      }
      queue_plan_purchased_run: {
        Args: { p_payment_id: string; p_renewal?: boolean }
        Returns: string
      }
      queue_platform_warning: {
        Args: { p_day: number; p_studio_id: string }
        Returns: string
      }
      queue_reservation_returned_email: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      queue_shift_notice: {
        Args: {
          p_dedupe: string
          p_payload: Json
          p_studio_id: string
          p_template: string
          p_user_id: string
        }
        Returns: string
      }
      queue_shift_notice_to_staff: {
        Args: {
          p_dedupe_prefix: string
          p_payload: Json
          p_studio_id: string
          p_template: string
        }
        Returns: number
      }
      queue_substitution: {
        Args: { p_new: string; p_occurrence_id: string; p_old: string }
        Returns: number
      }
      queue_waitlist_missed: { Args: { p_booking_id: string }; Returns: number }
      queue_waitlist_offer: { Args: { p_offer_id: string }; Returns: number }
      quiet_hours_shift: {
        Args: { p_ts: string; p_tz: string }
        Returns: string
      }
      rank_challenge: { Args: { p_challenge_id: string }; Returns: undefined }
      reassign_occurrence: {
        Args: { p_instructor_id: string; p_occurrence_id: string }
        Returns: Json
      }
      rebook_member: {
        Args: { p_booking: string; p_target: string }
        Returns: Json
      }
      rebook_run: {
        Args: { p_booking: string; p_target: string }
        Returns: Json
      }
      rebuild_dirty_public_schedules: { Args: never; Returns: Json }
      rebuild_member_timeline: {
        Args: { p_member_id: string }
        Returns: number
      }
      rebuild_studio_timeline: {
        Args: { p_studio_id: string }
        Returns: number
      }
      rebuild_timeline_rows: { Args: { p_member_id: string }; Returns: number }
      recheck_free_first_duplicate: {
        Args: { p_member_id: string }
        Returns: boolean
      }
      recompute_member_stats: {
        Args: { p_member_ids?: string[]; p_studio_id: string }
        Returns: number
      }
      recompute_participant: {
        Args: { p_participant_id: string }
        Returns: undefined
      }
      reconcile_booked_counts: {
        Args: { p_dry_run?: boolean; p_studio_id?: string }
        Returns: Json
      }
      reconcile_dashboard_narratives: { Args: never; Returns: Json }
      reconcile_notification_sends: { Args: never; Returns: Json }
      reconcile_push_sends: { Args: never; Returns: Json }
      record_ai_draft: {
        Args: {
          p_input_tokens: number
          p_member_id: string
          p_model: string
          p_output_tokens: number
          p_situation: string
          p_studio_id: string
        }
        Returns: Json
      }
      record_check_in: {
        Args: { p_booking_id: string; p_method: string }
        Returns: Json
      }
      record_class_pay: { Args: { p_occurrence_id: string }; Returns: Json }
      record_contact: {
        Args: { p_member_id: string; p_method: string; p_situation: string }
        Returns: Json
      }
      record_desk_dropin_paid: {
        Args: {
          p_amount_cents: number
          p_booking: string
          p_credit_cents?: number
          p_method: string
          p_reference: string
        }
        Returns: Json
      }
      record_document: {
        Args: {
          p_filename: string
          p_kind: string
          p_member_id: string
          p_mime?: string
          p_note?: string
          p_signed_at?: string
          p_size?: number
          p_storage_path: string
        }
        Returns: Json
      }
      record_guest_intro_refund: {
        Args: { p_purchase_id: string; p_reference: string }
        Returns: Json
      }
      record_manual_payment: {
        Args: {
          p_amount_cents: number
          p_booking_id?: string
          p_code?: string
          p_credit_cents?: number
          p_currency?: string
          p_description?: string
          p_kind: string
          p_member_id: string
          p_method: string
          p_method_note?: string
          p_paid_at?: string
          p_plan_id?: string
          p_reference?: string
          p_studio_id: string
        }
        Returns: Json
      }
      record_manual_payment_run: {
        Args: {
          p_amount_cents: number
          p_booking_id?: string
          p_code?: string
          p_credit_cents?: number
          p_currency?: string
          p_description?: string
          p_kind: string
          p_member_id: string
          p_method: string
          p_method_note?: string
          p_paid_at?: string
          p_plan_id?: string
          p_reference?: string
          p_studio_id: string
        }
        Returns: Json
      }
      record_pay_settlement: {
        Args: {
          p_instructor_id: string
          p_method: string
          p_paid_on: string
          p_period_id: string
          p_proof_path?: string
          p_reference?: string
        }
        Returns: Json
      }
      record_product_sale: {
        Args: {
          p_code?: string
          p_member_id?: string
          p_method?: string
          p_method_note?: string
          p_product_id: string
          p_quantity: number
          p_reference?: string
          p_studio_id: string
        }
        Returns: Json
      }
      record_refund: {
        Args: {
          p_amount_cents?: number
          p_payment_id: string
          p_reason?: string
          p_restock?: boolean
        }
        Returns: Json
      }
      record_reservation_paid_at_studio: {
        Args: { p_booking_id: string; p_method: string; p_reference?: string }
        Returns: Json
      }
      refresh_member_health: { Args: { p_member_id: string }; Returns: Json }
      refresh_studio_health: { Args: { p_studio_id: string }; Returns: number }
      refund_membership: {
        Args: {
          p_amount_cents?: number
          p_end?: boolean
          p_membership_id: string
          p_reason?: string
        }
        Returns: Json
      }
      refund_payment: {
        Args: {
          p_amount_cents?: number
          p_method?: string
          p_payment_id: string
          p_reason?: string
          p_reference?: string
        }
        Returns: Json
      }
      refund_payment_run: {
        Args: {
          p_amount_cents?: number
          p_method?: string
          p_payment_id: string
          p_reason?: string
          p_reference?: string
        }
        Returns: Json
      }
      register_device_token: {
        Args: {
          p_app_version: string
          p_platform: string
          p_studio_id: string
          p_token: string
        }
        Returns: undefined
      }
      release_hold: { Args: { p_booking_id: string }; Returns: Json }
      release_join_bookings_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      release_provisional_seats_run: {
        Args: { p_occurrence_id: string }
        Returns: number
      }
      remint_checkin_slug: { Args: { p_studio_id: string }; Returns: string }
      remove_instructor_login: {
        Args: { p_instructor_id: string }
        Returns: Json
      }
      remove_staff: { Args: { p_staff_id: string }; Returns: Json }
      render_email: {
        Args: {
          p_first_name?: string
          p_html: string
          p_payload: Json
          p_recipient_role?: string
          p_recipient_type: string
          p_studio_id: string
          p_subject: string
          p_template_key: string
          p_text: string
        }
        Returns: {
          html_body: string
          stripped: string[]
          subject: string
          text_body: string
        }[]
      }
      render_notification: {
        Args: { p_notification_id: string }
        Returns: {
          from_name: string
          html_body: string
          reply_to: string
          stripped: string[]
          subject: string
          text_body: string
          to_email: string
        }[]
      }
      reopen_availability_submission: {
        Args: { p_note?: string; p_submission_id: string }
        Returns: Json
      }
      reopen_for_walk_in: {
        Args: {
          p_email: string
          p_mobile: string
          p_name: string
          p_occurrence: string
        }
        Returns: Json
      }
      reopen_studio: { Args: { p_closure_id: string }; Returns: Json }
      reorder_plans: {
        Args: { p_plan_ids: string[]; p_studio_id: string }
        Returns: undefined
      }
      republish_open_shift: { Args: { p_occurrence_id: string }; Returns: Json }
      request_availability_changes: {
        Args: { p_note: string; p_submission_id: string }
        Returns: Json
      }
      request_availability_changes_run: {
        Args: { p_note: string; p_submission_id: string }
        Returns: Json
      }
      request_cover: {
        Args: {
          p_ask_instructor_id?: string
          p_occurrence_id: string
          p_reason?: string
        }
        Returns: Json
      }
      request_series_confirmations: {
        Args: { p_series_id: string }
        Returns: Json
      }
      requeue_rate_limit_drops: { Args: never; Returns: Json }
      resend_friend_invite: { Args: { p_member_id: string }; Returns: Json }
      resend_guest_invite: { Args: { p_member_id: string }; Returns: Json }
      resend_month_roster: {
        Args: { p_month: string; p_studio_id: string }
        Returns: Json
      }
      resend_plan_claim: { Args: { p_purchase_id: string }; Returns: Json }
      resend_reply_to: {
        Args: { p_address: string; p_from_name: string }
        Returns: string
      }
      reservation_credit_available: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: number
      }
      reservation_fee_exempt_run: {
        Args: { p_member_id: string }
        Returns: boolean
      }
      reservation_fee_terms: {
        Args: { p_member_id: string; p_occurrence_id: string }
        Returns: Json
      }
      reserve_free_first: { Args: { p_occurrence_id: string }; Returns: Json }
      resolve_checkin_code: {
        Args: { p_code: string }
        Returns: {
          email: string
          first_name: string
          last_name: string
          member_id: string
        }[]
      }
      resolve_unrecorded_all_ran: {
        Args: { p_period_id: string }
        Returns: Json
      }
      resolve_unrecorded_class: {
        Args: { p_choice: string; p_occurrence_id: string }
        Returns: Json
      }
      respond_to_offer: {
        Args: { p_accept: boolean; p_offer_id: string }
        Returns: Json
      }
      restore_desk_pay: { Args: { p_member_id: string }; Returns: Json }
      restore_record: { Args: { p_id: string; p_kind: string }; Returns: Json }
      restore_reservation_booking: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      restore_series: { Args: { p_series_id: string }; Returns: Json }
      retention_board: {
        Args: { p_studio_id: string }
        Returns: {
          class_at: string
          contacted_at: string
          days_since: number
          expires_on: string
          instructor_name: string
          last_contact_at: string
          last_contact_method: string
          member_id: string
          member_name: string
          offer_ends: string
          outcome: string
          outcome_days: number
          phone: string
          plan_name: string
          reason: string
          section: string
          suggested_message: string
          task_id: string
          task_status: string
          window_active: boolean
        }[]
      }
      retention_can_act: { Args: { p_studio_id: string }; Returns: boolean }
      retention_counts: { Args: { p_studio_id: string }; Returns: Json }
      retention_email_context: {
        Args: { p_member_id: string; p_situation: string }
        Returns: Json
      }
      retention_group_open: {
        Args: {
          p_audience: string
          p_member_ids: string[]
          p_studio_id: string
        }
        Returns: Json
      }
      retention_group_send: {
        Args: {
          p_ai?: boolean
          p_body: string
          p_body_html: string
          p_body_text: string
          p_fallback?: string
          p_group: string
          p_id: string
          p_member_ids: string[]
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      retention_group_test: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      retention_outcome_sweep: { Args: { p_now?: string }; Returns: number }
      retention_outcomes: { Args: { p_studio_id: string }; Returns: Json }
      retention_payment_failed: {
        Args: { p_studio_id: string }
        Returns: {
          attempts: number
          blocked: boolean
          failed_at: string
          member_id: string
          member_name: string
          next_try: string
          plan_name: string
          reason: string
        }[]
      }
      retention_task_kind: { Args: { p_situation: string }; Returns: string }
      retention_unconverted_count: {
        Args: { p_studio_id: string }
        Returns: number
      }
      return_booking_credit: {
        Args: { p_booking_id: string; p_note?: string }
        Returns: Json
      }
      return_reservation_credit: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      revoke_calendar_feed: {
        Args: { p_kind: string; p_studio_id: string }
        Returns: Json
      }
      revoke_device_token: { Args: { p_token: string }; Returns: number }
      roster_carry_due: {
        Args: { p_month: string; p_studio_id: string }
        Returns: string[]
      }
      roster_carry_plan: {
        Args: { p_instructor_id: string; p_month: string; p_studio_id: string }
        Returns: Json
      }
      roster_carry_preview: {
        Args: { p_month: string; p_studio_id: string }
        Returns: Json
      }
      roster_flex_marks: {
        Args: { p_occurrence_id: string }
        Returns: {
          booking_id: string
          moved_from: string
          nudged: boolean
        }[]
      }
      roster_table_render: {
        Args: { p_rows: Json }
        Returns: {
          html: string
          txt: string
        }[]
      }
      rrule_last_date: {
        Args: { p_rrule: string; p_starts_on: string }
        Returns: string
      }
      rrule_part: { Args: { p_key: string; p_rrule: string }; Returns: string }
      rrule_weekdays: { Args: { p_rrule: string }; Returns: number[] }
      run_anyway_preview: { Args: { p_occurrence_id: string }; Returns: Json }
      run_anyway_targets_run: {
        Args: { p_occurrence_id: string }
        Returns: {
          booked_at: string
          brought_by_member_id: string | null
          cancelled_at: string | null
          cancelled_by: string | null
          confirmed_at: string | null
          created_at: string
          credit_entry_id: string | null
          fee_charged_cents: number
          free_cancel_until: string | null
          hold_reason: string | null
          hold_until: string | null
          id: string
          is_demo: boolean
          is_join: boolean
          is_late_cancel: boolean
          member_id: string
          membership_id: string | null
          no_show_at: string | null
          no_show_by: string | null
          occurrence_id: string
          overridden_rules: string[] | null
          override_reason: string | null
          payment_source: Database["public"]["Enums"]["payment_source"] | null
          provisional: boolean
          release_reason:
            | Database["public"]["Enums"]["booking_release_reason"]
            | null
          reservation_credit_covered: boolean
          reservation_fee_waived: boolean
          reservation_pay_at_studio: boolean
          reservation_pay_at_studio_at: string | null
          source: Database["public"]["Enums"]["booking_source"]
          status: Database["public"]["Enums"]["booking_status"]
          studio_id: string
          updated_at: string
          waitlist_position: number | null
        }[]
        SetofOptions: {
          from: "*"
          to: "bookings"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      run_cancelled_class_anyway: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      run_cron_group: { Args: { p_fns: string[] }; Returns: Json }
      run_due_dashboard_narratives: { Args: never; Returns: Json }
      run_due_morning_briefs: { Args: never; Returns: Json }
      sales_history: {
        Args: {
          p_from: string
          p_plan_id?: string
          p_status?: string
          p_studio_id: string
          p_to: string
        }
        Returns: {
          amount_cents: number
          bought_on: string
          currency: string
          discount_cents: number
          discount_pct: number
          expires_on: string
          is_renewal: boolean
          member_id: string
          member_name: string
          membership_id: string
          payment_source: string
          plan_id: string
          plan_name: string
          plan_type: string
          sale_status: string
          starts_on: string
        }[]
      }
      sales_refunds: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: {
          amount_cents: number
          currency: string
          item: string
          member_name: string
          method: string
          reason: string
          reference: string
          refund_id: string
          settled_at: string
          status: string
        }[]
      }
      sales_totals: {
        Args: {
          p_from: string
          p_plan_id?: string
          p_status?: string
          p_studio_id: string
          p_to: string
        }
        Returns: Json
      }
      same_person_match: {
        Args: { p_member_id: string; p_studio_id: string }
        Returns: string[]
      }
      say_count: { Args: { n: number }; Returns: string }
      schedule_class_popup: { Args: { p_occurrence_id: string }; Returns: Json }
      schedule_post_data: {
        Args: {
          p_core_only?: boolean
          p_from: string
          p_instructor_id?: string
          p_studio_id: string
          p_to: string
        }
        Returns: Json
      }
      schedule_post_data_run: {
        Args: {
          p_core_only?: boolean
          p_from: string
          p_instructor_id?: string
          p_studio_id: string
          p_to: string
        }
        Returns: Json
      }
      schedule_range: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: {
          end_minutes: number
          ends_at: string
          growth_suggestion: Json
          has_growth_suggestion: boolean
          local_date: string
          local_end: string
          local_start: string
          occ_assignment_confirmed: boolean
          occ_assignment_requested: boolean
          occ_booked: number
          occ_cancellation_cause: string
          occ_capacity: number
          occ_confirmed: boolean
          occ_flex: boolean
          occ_free_first: Json
          occ_hidden: boolean
          occ_id: string
          occ_instructor_id: string
          occ_is_private: boolean
          occ_minimum: number
          occ_name: string
          occ_paid_count: number
          occ_reached_minimum: boolean
          occ_series_tier: string
          occ_staffing: string
          occ_standalone: boolean
          occ_status: string
          occ_tier: string
          occ_unpaid_count: number
          occ_waitlist: number
          room_name: string
          start_minutes: number
          starts_at: string
        }[]
      }
      seed_instructor_core_budgets: {
        Args: { p_studio_id?: string }
        Returns: Json
      }
      self_check_in: {
        Args: {
          p_accuracy_m?: number
          p_booking_id: string
          p_lat?: number
          p_lng?: number
        }
        Returns: Json
      }
      sell_plan_at_desk: {
        Args: {
          p_code?: string
          p_credit_cents?: number
          p_member: string
          p_method: string
          p_occurrence: string
          p_plan: string
          p_reference: string
          p_use_for_today: boolean
        }
        Returns: Json
      }
      send_availability_reminders: {
        Args: { p_period_start?: string; p_studio_id: string }
        Returns: Json
      }
      send_campaign: {
        Args: { p_campaign_id: string; p_when?: string }
        Returns: Json
      }
      send_campaign_test: { Args: { p_campaign_id: string }; Returns: Json }
      send_due_notifications: { Args: never; Returns: Json }
      send_message: {
        Args: { p_message_id: string }
        Returns: {
          body: string
          channel: Database["public"]["Enums"]["notif_channel"]
          created_at: string
          created_by: string | null
          error: string | null
          id: string
          member_id: string
          sent_at: string | null
          status: Database["public"]["Enums"]["message_status"]
          studio_id: string
          subject: string
          template_key: string | null
          updated_at: string
        }
        SetofOptions: {
          from: "*"
          to: "messages"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      send_retention_email: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_member_id: string
          p_situation: string
          p_subject: string
        }
        Returns: Json
      }
      send_retention_email_bulk: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_member_ids: string[]
          p_situation: string
          p_subject: string
        }
        Returns: Json
      }
      send_retention_test: {
        Args: {
          p_body_html: string
          p_body_text: string
          p_studio_id: string
          p_subject: string
        }
        Returns: Json
      }
      send_template_test: {
        Args: { p_key: string; p_studio_id: string }
        Returns: Json
      }
      send_via_resend: {
        Args: {
          p_from_domain?: string
          p_from_name: string
          p_html: string
          p_ics?: string
          p_reply_to: string
          p_subject: string
          p_text: string
          p_to: string
        }
        Returns: number
      }
      series_availability_warning: {
        Args: { p_series_id: string }
        Returns: Json
      }
      series_calendar_drift: {
        Args: { p_series_id: string }
        Returns: {
          local_when: string
          occurrence_id: string
          reason: string
          should_be: string
        }[]
      }
      series_confirmation_summary: {
        Args: { p_series_id: string }
        Returns: Json
      }
      series_counts: { Args: { p_series_id: string }; Returns: Json }
      series_impact: { Args: { p_series_id: string }; Returns: Json }
      series_rule_matches: {
        Args: {
          p_day: string
          p_ends_on: string
          p_rrule: string
          p_starts_on: string
        }
        Returns: boolean
      }
      set_auto_renew: {
        Args: { p_membership_id: string; p_on: boolean }
        Returns: Json
      }
      set_availability_exception: {
        Args: {
          p_date: string
          p_instructor_id: string
          p_note?: string
          p_ranges?: Json
        }
        Returns: number
      }
      set_class_type_instructors: {
        Args: { p_class_type_id: string; p_instructor_ids: string[] }
        Returns: number
      }
      set_creator_session: {
        Args: {
          p_campaign_id: string
          p_confirm?: boolean
          p_occurrence_id: string
        }
        Returns: Json
      }
      set_free_fee_choice: {
        Args: { p_booking_id: string; p_choice: string; p_note?: string }
        Returns: Json
      }
      set_free_first_override: {
        Args: { p_occurrence_id: string; p_value?: string }
        Returns: Json
      }
      set_insight_status: {
        Args: {
          p_insight_id: string
          p_status: Database["public"]["Enums"]["insight_status"]
        }
        Returns: {
          action_payload: Json
          action_type: string
          actioned_at: string | null
          actioned_by: string | null
          created_at: string
          dismissed_at: string | null
          estimated_impact_cents: number | null
          for_date: string
          id: string
          input_snapshot: Json | null
          model: string | null
          observation: string
          prompt_version: string | null
          recommended_action: string
          severity: string
          status: Database["public"]["Enums"]["insight_status"]
          studio_id: string
          subject_id: string | null
          subject_type: string | null
          title: string
          type: string
          updated_at: string
          why_it_matters: string
        }
        SetofOptions: {
          from: "*"
          to: "ai_insights"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      set_instructor_availability: {
        Args: {
          p_days: Json
          p_effective_from?: string
          p_effective_to?: string
          p_instructor_id: string
        }
        Returns: number
      }
      set_instructor_availability_rows: {
        Args: {
          p_days: Json
          p_effective_from?: string
          p_effective_to?: string
          p_instructor_id: string
        }
        Returns: number
      }
      set_instructor_class_types: {
        Args: { p_class_type_ids: string[]; p_instructor_id: string }
        Returns: number
      }
      set_instructor_core_budget: {
        Args: { p_instructor_id: string; p_n: number }
        Returns: Json
      }
      set_instructor_rate: {
        Args: {
          p_base_rate_cents?: number
          p_duo_rate_cents?: number
          p_effective_from: string
          p_full_house_total_cents?: number
          p_instructor_id: string
          p_note?: string
          p_pay_tier?: string
          p_per_head_rate_cents?: number
          p_per_head_threshold?: number
          p_private_rate_cents?: number
          p_trio_rate_cents?: number
        }
        Returns: Json
      }
      set_member_test_account: {
        Args: { p_member_id: string; p_on: boolean }
        Returns: Json
      }
      set_occurrence_always_runs: {
        Args: { p_occurrence_id: string; p_on: boolean }
        Returns: Json
      }
      set_occurrence_day_tier: {
        Args: {
          p_confirm_cancel?: boolean
          p_occurrence_id: string
          p_tier: string
        }
        Returns: Json
      }
      set_occurrence_day_tier_run: {
        Args: { p_occurrence_id: string; p_tier: string }
        Returns: Json
      }
      set_occurrence_guaranteed: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      set_occurrence_horizon: {
        Args: { p_confirm?: boolean; p_days: number; p_studio_id: string }
        Returns: Json
      }
      set_occurrence_visibility: {
        Args: { p_occurrence_id: string; p_visible: boolean }
        Returns: Json
      }
      set_publication_enabled: {
        Args: { p_enabled: boolean; p_studio_id: string }
        Returns: Json
      }
      set_push_dispatch_key: {
        Args: { p_key_hex: string; p_studio_id: string }
        Returns: undefined
      }
      set_series_flex: {
        Args: {
          p_flex: boolean
          p_minimum_bookings?: number
          p_series_id: string
        }
        Returns: Json
      }
      set_series_guarantee: {
        Args: {
          p_applies_from?: string
          p_core_cutoff_hours?: number
          p_min_bookings?: number
          p_series_id: string
          p_tier: Database["public"]["Enums"]["guarantee_tier"]
        }
        Returns: Json
      }
      set_staff_role: {
        Args: {
          p_role: Database["public"]["Enums"]["staff_role"]
          p_staff_id: string
        }
        Returns: Json
      }
      set_studio_complimentary: {
        Args: { p_note: string; p_studio_id: string }
        Returns: undefined
      }
      set_waiver_version: {
        Args: {
          p_body?: string
          p_content_hash?: string
          p_format: string
          p_requires_resign?: boolean
          p_storage_path?: string
          p_studio_id: string
        }
        Returns: Json
      }
      settle_payment_refund: {
        Args: {
          p_failure_code?: string
          p_refund_ref: string
          p_status: string
        }
        Returns: undefined
      }
      sign_waiver: { Args: { p_member_id: string }; Returns: Json }
      sign_waiver_document: {
        Args: {
          p_content_hash: string
          p_document_filename: string
          p_document_path: string
          p_document_size: number
          p_ip?: string
          p_member_id: string
          p_signature_path: string
          p_user_agent?: string
          p_version_id: string
        }
        Returns: Json
      }
      snapshot_start_headcount: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      snooze_task: {
        Args: {
          p_days: number
          p_member_id: string
          p_situation: string
          p_task_id: string
        }
        Returns: Json
      }
      staff_announcements: { Args: { p_studio_id: string }; Returns: Json }
      staff_attach_guest_purchase: {
        Args: { p_member_id: string; p_purchase_id: string }
        Returns: Json
      }
      staff_auto_renew: { Args: { p_member_id: string }; Returns: Json }
      staff_auto_renew_off: { Args: { p_membership_id: string }; Returns: Json }
      staff_auto_renew_retry: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      staff_auto_renew_states: {
        Args: { p_studio_id: string }
        Returns: {
          member_id: string
          state: string
        }[]
      }
      staff_auto_renew_summary: { Args: { p_studio_id: string }; Returns: Json }
      staff_banner_member_counts: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      staff_book_member: {
        Args: {
          p_member_id: string
          p_note?: string
          p_occurrence_id: string
          p_source: Json
        }
        Returns: Json
      }
      staff_booking_options: {
        Args: { p_member_id: string; p_occurrence_id: string }
        Returns: Json
      }
      staff_bootstrap: {
        Args: never
        Returns: {
          billing_days_left: number
          billing_locked: boolean
          billing_status: Database["public"]["Enums"]["platform_status"]
          email: string
          is_platform_admin: boolean
          location_name: string
          messages_enabled: boolean
          onboarding_complete: boolean
          publication_enabled: boolean
          role: Database["public"]["Enums"]["staff_role"]
          staff_id: string
          studio_currency: string
          studio_id: string
          studio_name: string
          studio_status: string
          studio_timezone: string
          studio_week_starts_on: number
          time_format: string
          unread_messages: number
          user_id: string
        }[]
      }
      staff_challenges: { Args: { p_studio_id: string }; Returns: Json }
      staff_delete_thread: { Args: { p_thread_id: string }; Returns: Json }
      staff_edit_availability_submission: {
        Args: { p_rows: Json; p_submission_id: string }
        Returns: Json
      }
      staff_mark_attended: {
        Args: { p_booking_id: string; p_reason?: string }
        Returns: Json
      }
      staff_mark_no_show: {
        Args: { p_booking_id: string; p_reason?: string }
        Returns: Json
      }
      staff_mark_thread_read: { Args: { p_thread_id: string }; Returns: Json }
      staff_message_thread: { Args: { p_thread_id: string }; Returns: Json }
      staff_message_threads: { Args: { p_studio_id: string }; Returns: Json }
      staff_plan_change: {
        Args: { p_action: string; p_args?: Json; p_membership_id: string }
        Returns: Json
      }
      staff_plan_changes: {
        Args: { p_studio_id: string }
        Returns: {
          kind: string
          member_id: string
          member_name: string
          membership_id: string
          new_plan_name: string
          on_date: string
          plan_name: string
          reason: string
        }[]
      }
      staff_remove_booking: {
        Args: { p_booking_id: string; p_note?: string; p_return?: boolean }
        Returns: Json
      }
      staff_send_message: {
        Args: {
          p_attachment_bytes?: number
          p_attachment_mime?: string
          p_attachment_name?: string
          p_attachment_path?: string
          p_body: string
          p_thread_id: string
        }
        Returns: Json
      }
      staff_set_member_phone: {
        Args: { p_member_id: string; p_phone: string }
        Returns: Json
      }
      staff_set_reservation_fee_waiver: {
        Args: { p_member_id: string; p_note?: string; p_on: boolean }
        Returns: Json
      }
      stamp_open_shift: {
        Args: { p_occurrence_id: string }
        Returns: undefined
      }
      step54_rewrite_overrides_run: {
        Args: { p_studio_id: string }
        Returns: Json
      }
      stripe_handle_charge_refunded: {
        Args: { p_obj: Json; p_studio_id: string }
        Returns: string
      }
      stripe_handle_checkout_completed: {
        Args: { p_obj: Json; p_studio_id: string }
        Returns: string
      }
      stripe_handle_invoice_failed: {
        Args: { p_obj: Json; p_studio_id: string }
        Returns: string
      }
      stripe_handle_invoice_paid: {
        Args: { p_obj: Json; p_studio_id: string }
        Returns: string
      }
      stripe_handle_subscription_changed: {
        Args: { p_deleted: boolean; p_obj: Json; p_studio_id: string }
        Returns: string
      }
      stripe_platform_handle: {
        Args: { p_obj: Json; p_type: string }
        Returns: string
      }
      stripe_platform_webhook: {
        Args: { p_payload: string; p_signature: string }
        Returns: Json
      }
      stripe_secret: { Args: { p_name?: string }; Returns: string }
      stripe_setting: { Args: { p_key: string }; Returns: string }
      stripe_webhook: {
        Args: { p_payload: string; p_signature: string }
        Returns: Json
      }
      student_check_begin: {
        Args: { p_school: string; p_studio_id: string }
        Returns: Json
      }
      student_check_decide: {
        Args: { p_approve: boolean; p_id: string }
        Returns: Json
      }
      student_check_finish: {
        Args: {
          p_expires: string
          p_id: string
          p_reason: string
          p_result: string
          p_school: string
          p_sig: string
          p_ts: number
        }
        Returns: Json
      }
      student_checks_list: { Args: { p_studio_id: string }; Returns: Json }
      student_checks_sweep: { Args: never; Returns: number }
      student_checks_tidy: { Args: { p_studio_id: string }; Returns: Json }
      student_may_add_photo: { Args: { p_name: string }; Returns: boolean }
      student_my_status: { Args: { p_studio_id: string }; Returns: Json }
      student_photos_cleared: {
        Args: { p_paths: string[]; p_studio_id: string }
        Returns: number
      }
      student_schools: { Args: { p_studio_id: string }; Returns: Json }
      student_tries_today_run: {
        Args: { p_member_id: string }
        Returns: number
      }
      student_verified_members: {
        Args: { p_occurrence_id: string }
        Returns: Json
      }
      student_verified_run: { Args: { p_member_id: string }; Returns: boolean }
      student_verify_until_run: {
        Args: { p_id_expires: string; p_studio_id: string }
        Returns: string
      }
      studio_billing_state: {
        Args: { p_studio_id: string }
        Returns: {
          days_left: number
          grace_ends_at: string
          has_card: boolean
          locked: boolean
          status: Database["public"]["Enums"]["platform_status"]
          trial_ends_at: string
        }[]
      }
      studio_by_slug: {
        Args: { p_slug: string; p_with_plans?: boolean }
        Returns: {
          accent_color: string
          android_package: string
          android_sha256_fingerprints: string
          app_banner_name: string
          app_store_url: string
          buy: Json
          currency: string
          free_first_class_enabled: boolean
          gift_card_image_url: string
          gift_enabled: boolean
          gift_min_cents: number
          gift_presets: number[]
          google_play_url: string
          id: string
          install_welcome: string
          ios_bundle_id: string
          ios_team_id: string
          login_image_focus_x: number
          login_image_focus_y: number
          login_image_url: string
          login_tagline: string
          logo_url: string
          name: string
          slug: string
          theme_preset: Database["public"]["Enums"]["theme_preset"]
          time_format: string
          timezone: string
        }[]
      }
      studio_closed_at: {
        Args: { p_ends_at: string; p_starts_at: string; p_studio_id: string }
        Returns: boolean
      }
      studio_day_bounds: {
        Args: { p_day: string; p_studio_id: string }
        Returns: {
          day_end: string
          day_start: string
        }[]
      }
      studio_hides_unstaffed: {
        Args: { p_studio_id: string }
        Returns: boolean
      }
      studio_invite_preview: {
        Args: { p_token: string }
        Returns: Database["public"]["CompositeTypes"]["invite_preview"]
        SetofOptions: {
          from: "*"
          to: "invite_preview"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      studio_invoice_details: { Args: { p_studio_id: string }; Returns: Json }
      studio_is_locked: { Args: { p_studio_id: string }; Returns: boolean }
      studio_member_settings: {
        Args: { p_studio_id: string }
        Returns: {
          booking_cutoff_minutes: number
          cancellation_cutoff_minutes: number
          checkin_closes_minutes_after: number
          checkin_opens_minutes_before: number
          guest_passes_enabled: boolean
          has_payment_provider: boolean
          waitlist_enabled: boolean
          week_starts_on: number
        }[]
      }
      studio_opened_on: { Args: { p_studio_id: string }; Returns: string }
      studio_peak_windows: {
        Args: { p_studio_id: string }
        Returns: {
          day_of_week: number
          ends_at: string
          id: string
          starts_at: string
          upcoming: number
        }[]
      }
      studio_reminder_hours: { Args: { p_studio_id: string }; Returns: number }
      studio_revenue_between: {
        Args: { p_from: string; p_studio_id: string; p_to: string }
        Returns: number
      }
      studio_setup_state: { Args: { p_studio_id: string }; Returns: Json }
      studio_standard_rate: { Args: { p_studio_id: string }; Returns: Json }
      studio_team: {
        Args: { p_studio_id: string }
        Returns: {
          email: string
          is_self: boolean
          last_sign_in_at: string
          name: string
          role: Database["public"]["Enums"]["staff_role"]
          staff_id: string
          status: string
        }[]
      }
      studio_template_enabled: {
        Args: { p_key: string; p_studio_id: string }
        Returns: boolean
      }
      studio_today: { Args: { p_studio_id: string }; Returns: string }
      studio_unconfirmed_pay_count: {
        Args: { p_studio_id: string }
        Returns: number
      }
      studio_uses_payroll: { Args: { p_studio_id: string }; Returns: boolean }
      studio_uses_seat_caps: { Args: { p_studio_id: string }; Returns: boolean }
      studio_week_start: {
        Args: { p_date: string; p_studio_id: string }
        Returns: string
      }
      studios_due_for_brief: {
        Args: { p_now?: string }
        Returns: {
          local_date: string
          studio_id: string
        }[]
      }
      submit_availability: {
        Args: {
          p_days: Json
          p_instructor_id: string
          p_period_start: string
          p_submit?: boolean
        }
        Returns: Json
      }
      swap_group_guest: {
        Args: {
          p_group_purchase_id: string
          p_new_email: string
          p_old_email: string
        }
        Returns: Json
      }
      swap_instructors: {
        Args: { p_occurrence_a: string; p_occurrence_b: string }
        Returns: Json
      }
      sweep_auto_renew: { Args: never; Returns: Json }
      sweep_availability_reminders: { Args: never; Returns: Json }
      sweep_booked_count_reconcile: { Args: never; Returns: Json }
      sweep_challenges: { Args: never; Returns: Json }
      sweep_checkout_rescue: { Args: { p_now?: string }; Returns: Json }
      sweep_class_ended_unmarked: { Args: never; Returns: Json }
      sweep_commitments: { Args: never; Returns: Json }
      sweep_cover_escalations: { Args: never; Returns: number }
      sweep_creator_reads: { Args: { p_now?: string }; Returns: Json }
      sweep_creator_reminders: { Args: { p_now?: string }; Returns: number }
      sweep_daily_money_checks: { Args: never; Returns: Json }
      sweep_flex_rescue: { Args: { p_now?: string }; Returns: Json }
      sweep_free_duplicate_holds: { Args: never; Returns: Json }
      sweep_free_reservation_dues: { Args: { p_now?: string }; Returns: Json }
      sweep_growth_insights: {
        Args: { p_studio_id: string; p_week: string }
        Returns: Json
      }
      sweep_growth_insights_all: { Args: { p_now?: string }; Returns: Json }
      sweep_guest_waivers: { Args: never; Returns: Json }
      sweep_inbound_replies: { Args: never; Returns: Json }
      sweep_instructor_class_reminders: {
        Args: { p_now?: string }
        Returns: Json
      }
      sweep_instructor_confirmations: { Args: never; Returns: Json }
      sweep_late_flex: { Args: never; Returns: Json }
      sweep_membership_expiring: { Args: never; Returns: Json }
      sweep_membership_periods: { Args: never; Returns: Json }
      sweep_no_shows: { Args: never; Returns: Json }
      sweep_owner_reviews: { Args: { p_now?: string }; Returns: number }
      sweep_peak_cutoff_reminders: { Args: never; Returns: Json }
      sweep_plan_claim_reminders: { Args: never; Returns: number }
      sweep_platform_billing: { Args: never; Returns: Json }
      sweep_public_schedule_alarm: { Args: never; Returns: Json }
      sweep_push_broadcasts: { Args: never; Returns: Json }
      sweep_resend_webhooks: { Args: never; Returns: Json }
      sweep_roster_carry: { Args: never; Returns: Json }
      sweep_unpaid_dropins: { Args: never; Returns: Json }
      sweep_waitlist: { Args: never; Returns: Json }
      sweep_week_confirmations: { Args: never; Returns: Json }
      sweep_weekly_campaigns: {
        Args: { p_now?: string; p_studio_id: string }
        Returns: number
      }
      sweep_weekly_campaigns_all: { Args: { p_now?: string }; Returns: number }
      template_sample_context: {
        Args: { p_first_name: string; p_studio_id: string; p_to_email: string }
        Returns: Json
      }
      tier_suggestions: {
        Args: { p_studio_id: string }
        Returns: {
          avg_booked: number
          below_or_met: number
          class_name: string
          considered: number
          current_tier: string
          sentence: string
          series_id: string
          suggested_tier: string
        }[]
      }
      timetable_horizon: { Args: { p_studio_id: string }; Returns: Json }
      unconfirmed_summary: {
        Args: {
          p_studio_id: string
          p_week_start?: string
          p_within_days?: number
        }
        Returns: Json
      }
      unfreeze_membership: { Args: { p_membership_id: string }; Returns: Json }
      unfreeze_membership_run: {
        Args: { p_membership_id: string }
        Returns: Json
      }
      unpublish_announcement: { Args: { p_id: string }; Returns: Json }
      unsubscribe_marketing: {
        Args: { p_token: string }
        Returns: {
          already: boolean
          studio_name: string
        }[]
      }
      update_announcement: {
        Args: {
          p_audience: string
          p_body: string
          p_ends_at: string
          p_id: string
          p_kind?: string
          p_link_label?: string
          p_link_url?: string
          p_pinned: boolean
          p_starts_at: string
          p_title: string
        }
        Returns: Json
      }
      update_challenge: {
        Args: {
          p_challenge_id: string
          p_class_type_ids?: Json
          p_description?: string
          p_ends_on: string
          p_goal_value: number
          p_join_deadline: string
          p_leaderboard?: boolean
          p_reward?: string
          p_starts_on: string
          p_title: string
          p_type: Database["public"]["Enums"]["challenge_type"]
        }
        Returns: undefined
      }
      update_series: {
        Args: {
          p_capacity: number
          p_class_type_id: string
          p_confirm?: boolean
          p_description: string
          p_duration_minutes: number
          p_effective_from?: string
          p_ends_on: string
          p_instructor_id: string
          p_name: string
          p_room_id: string
          p_rrule: string
          p_series_id: string
          p_starts_on: string
          p_time_of_day: string
        }
        Returns: Json
      }
      url_component_encode: { Args: { p: string }; Returns: string }
      verify_stripe_signature: {
        Args: { p_payload: string; p_secret: string; p_signature: string }
        Returns: boolean
      }
      warm_public_schedules: { Args: never; Returns: Json }
      website_message_begin: {
        Args: {
          p_email: string
          p_first_name: string
          p_honeypot: string
          p_message: string
          p_page_url: string
          p_phone: string
          p_slug: string
        }
        Returns: Json
      }
      website_message_refusal: { Args: { p_reason: string }; Returns: string }
      withdraw_application: { Args: { p_occurrence_id: string }; Returns: Json }
      withdraw_cover_request: { Args: { p_request_id: string }; Returns: Json }
      withdraw_free_fee_notices_run: {
        Args: { p_booking_id: string }
        Returns: number
      }
      withdraw_from_shift: { Args: { p_occurrence_id: string }; Returns: Json }
      wrapped_admin: { Args: { p_season_id: string }; Returns: Json }
      wrapped_attended_run: {
        Args: { p_as_of: string; p_studio_id: string }
        Returns: {
          booked_at: string
          booking_id: string
          burn: number
          capacity: number
          coach: string
          first_name: string
          instructor_id: string
          is_staff: boolean
          last_name: string
          local_start: string
          member_id: string
          minutes: number
          occurrence_id: string
          starts_at: string
          type_name: string
        }[]
      }
      wrapped_coach_admin: { Args: { p_season_id: string }; Returns: Json }
      wrapped_coach_card_run: {
        Args: {
          p_as_of: string
          p_instructor_id: string
          p_season_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      wrapped_coach_email_tokens_run: {
        Args: { p_season_id: string; p_studio_id: string }
        Returns: {
          instructor_id: string
          tokens: Json
        }[]
      }
      wrapped_coach_extras_run: {
        Args: {
          p_instructor_id: string
          p_next_occurrence_id: string
          p_season_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      wrapped_coach_live_season_run: {
        Args: { p_studio_id: string }
        Returns: string
      }
      wrapped_coach_preview_extras: {
        Args: {
          p_instructor_id: string
          p_next_occurrence_id?: string
          p_season_id: string
        }
        Returns: Json
      }
      wrapped_coach_queue_run: {
        Args: { p_resume: boolean; p_season_id: string }
        Returns: Json
      }
      wrapped_coach_rows_run: {
        Args: {
          p_as_of: string
          p_season_id: string
          p_studio_id: string
          p_upcoming_from?: string
        }
        Returns: {
          biggest_class_capacity: number
          biggest_class_date: string
          biggest_class_size: number
          biggest_class_time: string
          biggest_class_type: string
          busiest_dow: number
          busiest_hour: number
          busiest_weekday: string
          checkins_total: number
          classes_taught: number
          coach: string
          covers_taken: number
          first_class_date: string
          first_class_time: string
          first_class_type: string
          first_timers_bought: number
          first_timers_returned: number
          first_timers_welcomed: number
          flames_lit: number
          full_houses: number
          instructor_id: string
          longest_weekly_streak: number
          minutes_taught: number
          next_class_booked: number
          next_class_date: string
          next_class_time: string
          next_class_type: string
          next_occurrence_id: string
          persona: string
          persona_band: number
          regular_1: string
          regular_1_classes: number
          regular_2: string
          regular_2_classes: number
          regular_3: string
          regular_3_classes: number
          signature_type: string
          signature_type_count: number
          unique_members: number
        }[]
      }
      wrapped_coach_send_test: { Args: { p_season_id: string }; Returns: Json }
      wrapped_coach_set_goal: {
        Args: { p_kind: string; p_studio_id: string; p_target: number }
        Returns: Json
      }
      wrapped_coach_set_status: {
        Args: {
          p_action: string
          p_confirm_early?: boolean
          p_season_id: string
        }
        Returns: Json
      }
      wrapped_coach_targets_run: {
        Args: { p_season_id: string; p_studio_id: string }
        Returns: {
          classes: number
          coach: string
          email_ok: boolean
          first_name: string
          instructor_id: string
          members: number
          push_ok: boolean
          user_id: string
        }[]
      }
      wrapped_eligible_members: { Args: { p_season_id: string }; Returns: Json }
      wrapped_eligible_run: {
        Args: { p_member_id: string; p_season_id: string; p_studio_id: string }
        Returns: boolean
      }
      wrapped_email_preview: {
        Args: { p_kind: string; p_season_id: string; p_subject_id: string }
        Returns: Json
      }
      wrapped_email_sample_run: {
        Args: { p_kind: string; p_season_id: string }
        Returns: Json
      }
      wrapped_email_template_sample_run: {
        Args: { p_key: string; p_studio_id: string }
        Returns: Json
      }
      wrapped_email_tokens_run: {
        Args: { p_season_id: string; p_studio_id: string }
        Returns: {
          member_id: string
          tokens: Json
        }[]
      }
      wrapped_extras_run: {
        Args: { p_member_id: string; p_season_id: string; p_studio_id: string }
        Returns: Json
      }
      wrapped_gift_apply_run: {
        Args: {
          p_gift: Json
          p_html: string
          p_subject: string
          p_text: string
        }
        Returns: {
          html: string
          subject: string
          txt: string
        }[]
      }
      wrapped_gift_banner_html: {
        Args: {
          p_eyebrow: string
          p_headline: string
          p_image_url: string
          p_link: string
          p_note: string
        }
        Returns: string
      }
      wrapped_gift_bar_html: { Args: { p_sizes: string }; Returns: string }
      wrapped_live_season_run: {
        Args: { p_studio_id: string }
        Returns: string
      }
      wrapped_member_card_run: {
        Args: {
          p_as_of: string
          p_member_id: string
          p_season_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      wrapped_member_rows_run: {
        Args: {
          p_as_of: string
          p_badge_plan_ids?: string[]
          p_season_id: string
          p_studio_id: string
          p_upcoming_from?: string
        }
        Returns: {
          classes: number
          coach_1: string
          coach_1_classes: number
          coach_1_id: string
          coach_2: string
          coach_2_classes: number
          coach_2_id: string
          coach_3: string
          coach_3_classes: number
          coach_3_id: string
          day_one_number: number
          eligible_members: number
          favourite_type: string
          favourite_type_count: number
          first_class_coach: string
          first_class_date: string
          first_class_time: string
          first_class_type: string
          first_name: string
          flames: number
          founding_badge: boolean
          last_name: string
          live_plan_ends: string
          live_plan_name: string
          longest_weekly_streak: number
          member_id: string
          minutes: number
          most_active_dow: number
          most_active_hour: number
          most_active_weekday: string
          paid_plan_credits: number
          paid_plan_ends: string
          paid_plan_name: string
          paid_plan_unlimited: boolean
          persona: string
          persona_band: number
          rank_in_studio: number
          spot_coach: string
          spot_date: string
          spot_exact: boolean
          spot_occurrence_id: string
          spot_spaces_left: number
          spot_time: string
          spot_type: string
          streak_alive: boolean
          top_percent: number
          version: string
        }[]
      }
      wrapped_message_run: {
        Args: { p_key: string; p_studio_id: string }
        Returns: {
          body: string
          subject: string
        }[]
      }
      wrapped_offer_line_run: { Args: { p_season_id: string }; Returns: string }
      wrapped_offer_members_run: {
        Args: { p_season_id: string; p_studio_id: string }
        Returns: {
          member_id: string
        }[]
      }
      wrapped_offer_merge_run: {
        Args: { p_first: Json; p_wrapped: Json }
        Returns: Json
      }
      wrapped_offer_phrase_run: {
        Args: { p_pct: number; p_plan_ids: string[]; p_studio_id: string }
        Returns: string
      }
      wrapped_offer_plans_run: {
        Args: { p_plan_ids: string[]; p_studio_id: string }
        Returns: {
          id: string
          name: string
          ord: number
          period: string
          renews: boolean
        }[]
      }
      wrapped_plan_buyable_run: {
        Args: { p_plan_id: string }
        Returns: boolean
      }
      wrapped_preview: {
        Args: { p_kind: string; p_season_id: string; p_subject_id: string }
        Returns: Json
      }
      wrapped_preview_extras: {
        Args: { p_member_id: string; p_season_id: string }
        Returns: Json
      }
      wrapped_preview_selling: {
        Args: { p_member_id: string; p_season_id: string }
        Returns: Json
      }
      wrapped_queue_run: {
        Args: { p_resume: boolean; p_season_id: string }
        Returns: Json
      }
      wrapped_save_settings: {
        Args: { p_fields: Json; p_season_id: string }
        Returns: Json
      }
      wrapped_selling_run: {
        Args: {
          p_member_id: string
          p_sample: boolean
          p_season_id: string
          p_studio_id: string
        }
        Returns: Json
      }
      wrapped_send_test: { Args: { p_season_id: string }; Returns: Json }
      wrapped_set_coach_image: {
        Args: { p_fields: Json; p_instructor_id: string }
        Returns: Json
      }
      wrapped_set_font: {
        Args: {
          p_confirmed: boolean
          p_italic_path: string
          p_regular_path: string
          p_studio_id: string
        }
        Returns: Json
      }
      wrapped_set_status: {
        Args: {
          p_action: string
          p_confirm_early?: boolean
          p_season_id: string
        }
        Returns: Json
      }
      wrapped_targets_run: {
        Args: { p_season_id: string; p_studio_id: string }
        Returns: {
          classes: number
          email_ok: boolean
          first_name: string
          marketing_token: string
          member_id: string
          push_ok: boolean
        }[]
      }
      wrapped_title_run: { Args: { p_season_id: string }; Returns: string }
      write_reservation_credit: {
        Args: { p_booking_id: string }
        Returns: undefined
      }
      xendit_activate_success_internal: {
        Args: { p_payment_id: string; p_purchase_id: string; p_source?: string }
        Returns: string
      }
      xendit_apply_session: {
        Args: {
          p_payment_id?: string
          p_purchase_id: string
          p_session_status: string
        }
        Returns: Json
      }
      xendit_attach_session: {
        Args: {
          p_link_url: string
          p_purchase_id: string
          p_session_id: string
        }
        Returns: undefined
      }
      xendit_begin_product_purchase: {
        Args: {
          p_code?: string
          p_product_id: string
          p_quantity: number
          p_studio_id: string
        }
        Returns: {
          amount_cents: number
          credit_applied_cents: number
          currency: string
          purchase_id: string
        }[]
      }
      xendit_begin_purchase: {
        Args: { p_code?: string; p_plan_id: string; p_studio_id: string }
        Returns: {
          amount_cents: number
          credit_applied_cents: number
          currency: string
          purchase_id: string
        }[]
      }
      xendit_begin_reservation: {
        Args: { p_booking_id: string; p_studio_id: string }
        Returns: {
          amount_cents: number
          currency: string
          purchase_id: string
        }[]
      }
      xendit_checkout_context: {
        Args: { p_studio_id: string }
        Returns: {
          secret_key_ciphertext: string
          test_mode: boolean
        }[]
      }
      xendit_fail_purchase_internal: {
        Args: { p_purchase_id: string; p_reason: string; p_status: string }
        Returns: undefined
      }
      xendit_failed_notice_run: {
        Args: { p_plan_name: string; p_purchase_id: string }
        Returns: string
      }
      xendit_note_token_run: {
        Args: { p_data: Json; p_purchase_id: string }
        Returns: undefined
      }
      xendit_purchase_set_save: {
        Args: { p_on: boolean; p_purchase_id: string }
        Returns: Json
      }
      xendit_recent_events: {
        Args: { p_studio_id: string }
        Returns: {
          error: string
          event_type: string
          processed_at: string
          received_at: string
          result: string
        }[]
      }
      xendit_reconcile_preview: {
        Args: { p_now?: string }
        Returns: {
          has_member: boolean
          outcome: string
          plan_name: string
          purchase_id: string
          recipient: string
          started_at: string
          studio_id: string
          superseded_by: string
        }[]
      }
      xendit_reconcile_sweep: { Args: { p_now?: string }; Returns: Json }
      xendit_refund_context: {
        Args: { p_payment_id: string }
        Returns: {
          amount_cents: number
          currency: string
          is_xendit: boolean
          payment_ref: string
          remaining_cents: number
          secret_key_ciphertext: string
        }[]
      }
      xendit_reprocess_ignored: { Args: { p_studio_id: string }; Returns: Json }
      xendit_resolve_purchase: { Args: { p_data: Json }; Returns: string }
      xendit_return_check_apply: {
        Args: {
          p_payment_id?: string
          p_purchase_id: string
          p_session_status: string
        }
        Returns: Json
      }
      xendit_return_check_claim: {
        Args: { p_now?: string; p_purchase_id: string }
        Returns: Json
      }
      xendit_return_check_note: {
        Args: { p_purchase_id: string; p_result: string }
        Returns: undefined
      }
      xendit_same_email_run: {
        Args: { p_a: string; p_b: string }
        Returns: boolean
      }
      xendit_set_customer: {
        Args: { p_customer_id: string; p_studio_id: string }
        Returns: undefined
      }
      xendit_superseded_run: {
        Args: { p_purchase_id: string }
        Returns: string
      }
      xendit_webhook: {
        Args: { p_event: Json; p_token: string }
        Returns: Json
      }
    }
    Enums: {
      billing_interval: "week" | "month" | "quarter" | "year"
      booking_release_reason:
        | "member_cancelled"
        | "late_cancelled"
        | "studio_released"
        | "trial_not_confirmed"
      booking_source: "member" | "staff" | "front_desk" | "import"
      booking_status:
        | "booked"
        | "waitlisted"
        | "cancelled"
        | "late_cancelled"
        | "attended"
        | "no_show"
        | "pending_payment"
      cancellation_cause:
        | "unmet_minimum"
        | "studio_fault"
        | "force_majeure"
        | "closure"
        | "no_instructor"
        | "replaced_by_private"
      challenge_audience: "member" | "instructor"
      challenge_status: "draft" | "scheduled" | "active" | "ended" | "archived"
      challenge_type: "class_count" | "streak" | "class_type_count"
      checkin_method:
        | "qr"
        | "staff"
        | "kiosk"
        | "self"
        | "instructor"
        | "import"
      credit_reason:
        | "purchase"
        | "booking"
        | "cancellation_refund"
        | "expiry"
        | "freeze_adjustment"
        | "manual"
      guarantee_tier: "core" | "flex" | "always"
      import_status:
        | "uploaded"
        | "validating"
        | "dry_run_complete"
        | "importing"
        | "complete"
        | "failed"
        | "rolled_back"
      insight_status: "new" | "actioned" | "dismissed" | "expired"
      member_status: "lead" | "active" | "inactive" | "archived"
      membership_status:
        | "trialing"
        | "active"
        | "past_due"
        | "frozen"
        | "cancelled"
        | "expired"
      message_sender_kind: "member" | "staff"
      message_status: "draft" | "queued" | "sent" | "failed"
      note_category: "general" | "injury" | "medical" | "preference" | "admin"
      notif_channel: "email" | "push" | "in_app"
      notif_status:
        | "scheduled"
        | "sending"
        | "sent"
        | "delivered"
        | "failed"
        | "cancelled"
      occurrence_status: "scheduled" | "cancelled" | "completed"
      pay_model: "per_class"
      pay_period_status: "open" | "closed"
      pay_record_type: "class" | "conversion" | "adjustment"
      payment_provider: "manual" | "stripe" | "xendit"
      payment_source:
        | "membership"
        | "class_pack"
        | "drop_in"
        | "comp"
        | "gift_card"
        | "group"
        | "private"
      payment_status:
        | "pending"
        | "succeeded"
        | "failed"
        | "refunded"
        | "partially_refunded"
      plan_type: "recurring" | "class_pack" | "drop_in" | "trial" | "group"
      platform_status:
        | "trialing"
        | "active"
        | "past_due"
        | "locked"
        | "cancelled"
        | "complimentary"
      series_status: "active" | "ended" | "cancelled" | "archived"
      session_kind: "group" | "private" | "duo" | "trio"
      staff_role: "owner" | "manager" | "instructor" | "front_desk"
      staffing_state: "assigned" | "open" | "pending_approval"
      theme_preset: "warm" | "clean" | "calm" | "bold"
    }
    CompositeTypes: {
      book_class_result: {
        booking_id: string | null
        status: Database["public"]["Enums"]["booking_status"] | null
        payment_source: Database["public"]["Enums"]["payment_source"] | null
        waitlist_position: number | null
        failure_reason: string | null
      }
      cancel_result: {
        status: Database["public"]["Enums"]["booking_status"] | null
        credit_returned: boolean | null
        reason: string | null
        offer_made: boolean | null
      }
      invite_acceptance: {
        user_id: string | null
        studio_id: string | null
        studio_slug: string | null
        email: string | null
        failure_reason: string | null
      }
      invite_preview: {
        studio_name: string | null
        email: string | null
        expires_at: string | null
        state: string | null
      }
      member_claim: {
        user_id: string | null
        member_id: string | null
        studio_slug: string | null
        email: string | null
        failure_reason: string | null
      }
      provision_result: {
        studio_id: string | null
        invite_token: string | null
        expires_at: string | null
        failure_reason: string | null
      }
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      billing_interval: ["week", "month", "quarter", "year"],
      booking_release_reason: [
        "member_cancelled",
        "late_cancelled",
        "studio_released",
        "trial_not_confirmed",
      ],
      booking_source: ["member", "staff", "front_desk", "import"],
      booking_status: [
        "booked",
        "waitlisted",
        "cancelled",
        "late_cancelled",
        "attended",
        "no_show",
        "pending_payment",
      ],
      cancellation_cause: [
        "unmet_minimum",
        "studio_fault",
        "force_majeure",
        "closure",
        "no_instructor",
        "replaced_by_private",
      ],
      challenge_audience: ["member", "instructor"],
      challenge_status: ["draft", "scheduled", "active", "ended", "archived"],
      challenge_type: ["class_count", "streak", "class_type_count"],
      checkin_method: ["qr", "staff", "kiosk", "self", "instructor", "import"],
      credit_reason: [
        "purchase",
        "booking",
        "cancellation_refund",
        "expiry",
        "freeze_adjustment",
        "manual",
      ],
      guarantee_tier: ["core", "flex", "always"],
      import_status: [
        "uploaded",
        "validating",
        "dry_run_complete",
        "importing",
        "complete",
        "failed",
        "rolled_back",
      ],
      insight_status: ["new", "actioned", "dismissed", "expired"],
      member_status: ["lead", "active", "inactive", "archived"],
      membership_status: [
        "trialing",
        "active",
        "past_due",
        "frozen",
        "cancelled",
        "expired",
      ],
      message_sender_kind: ["member", "staff"],
      message_status: ["draft", "queued", "sent", "failed"],
      note_category: ["general", "injury", "medical", "preference", "admin"],
      notif_channel: ["email", "push", "in_app"],
      notif_status: [
        "scheduled",
        "sending",
        "sent",
        "delivered",
        "failed",
        "cancelled",
      ],
      occurrence_status: ["scheduled", "cancelled", "completed"],
      pay_model: ["per_class"],
      pay_period_status: ["open", "closed"],
      pay_record_type: ["class", "conversion", "adjustment"],
      payment_provider: ["manual", "stripe", "xendit"],
      payment_source: [
        "membership",
        "class_pack",
        "drop_in",
        "comp",
        "gift_card",
        "group",
        "private",
      ],
      payment_status: [
        "pending",
        "succeeded",
        "failed",
        "refunded",
        "partially_refunded",
      ],
      plan_type: ["recurring", "class_pack", "drop_in", "trial", "group"],
      platform_status: [
        "trialing",
        "active",
        "past_due",
        "locked",
        "cancelled",
        "complimentary",
      ],
      series_status: ["active", "ended", "cancelled", "archived"],
      session_kind: ["group", "private", "duo", "trio"],
      staff_role: ["owner", "manager", "instructor", "front_desk"],
      staffing_state: ["assigned", "open", "pending_approval"],
      theme_preset: ["warm", "clean", "calm", "bold"],
    },
  },
} as const

