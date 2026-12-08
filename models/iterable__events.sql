{{ config(
        materialized='table' if target.type == 'lakecompute' else 'incremental',
        unique_key=['unique_event_id'],
        incremental_strategy='insert_overwrite' if target.type in ('bigquery', 'spark', 'databricks') else 'delete+insert',
        partition_by={"field": "created_on", "data_type": "date"} if target.type not in ('spark', 'databricks', 'duckdb') else ['created_on'],
        file_format='delta',
        on_schema_change='fail'
    ) 
}}

{% set using_event_webhook = (var('iterable__using_event_extension', True) or var('iterable__using_event_webhook', True)) %}

with events as (

    select *
    from {{ ref('stg_iterable__event') }}

    {% if is_incremental() %}
    where created_on >= {{ iterable.iterable_lookback(
        from_date="max(created_on)",
        datepart='day', 
        interval=var('iterable_lookback_window', 7)) }}
    {% endif %}

), campaign as (

    select *
    from {{ ref('int_iterable__recurring_campaigns') }}


{% if using_event_webhook %}
), event_webhook as (

    select *
    from {{ ref('stg_iterable__event_webhook') }}
{% endif %}

), users as (

    select *
    from {{ ref('int_iterable__latest_user') }}

), message_type_channel as (

    select *
    from {{ ref('int_iterable__message_type_channel') }}

), template as (

    select *
    from {{ ref('int_iterable__latest_template') }}

), event_join as (

    select 
        events.*,
        campaign.campaign_name,
        campaign.campaign_type,
        campaign.is_campaign_recurring,
        campaign.recurring_campaign_name,
        campaign.recurring_campaign_id,

        users.user_id,
        users.first_name || ' ' || users.last_name as user_full_name,

        message_type_channel.message_type_name,
        message_type_channel.message_medium,
        message_type_channel.channel_id,
        message_type_channel.channel_name,
        message_type_channel.channel_type

        {% if using_event_webhook %}
        {% set exclude_fields = ["source_relation", "unique_user_key","_fivetran_user_id","event_id", "content_id", "_fivetran_synced", "unique_event_id"] %}
        , {{ dbt_utils.star(from=ref('stg_iterable__event_webhook'), except=exclude_fields, relation_alias="event_webhook") }}
        {% endif %}

        ,
        campaign.template_id,
        template.template_name,
        template.creator_user_id as template_creator_user_id
        
    from events

    {% if using_event_webhook %}
    left join event_webhook
        on events.unique_event_id = event_webhook.unique_event_id
        and events.source_relation = event_webhook.source_relation
    {% endif %}

    left join campaign
        on events.campaign_id = campaign.campaign_id
        and events.source_relation = campaign.source_relation
    left join users
        on events.unique_user_key = users.unique_user_key -- unique_user_key = _fivetran_user_id if exists, otherwise email
        and events.source_relation = users.source_relation
    left join message_type_channel
        on events.message_type_id = message_type_channel.message_type_id
        and events.source_relation = message_type_channel.source_relation
    left join template
        on campaign.template_id = template.template_id
        and events.source_relation = template.source_relation
)

select *
from event_join