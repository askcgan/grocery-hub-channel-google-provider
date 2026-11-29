# Pub/Sub topics: ONLY topics with an active consumer (Phase 1 §2.4 & Task 1.2).
#
# - grocery.order.lifecycle (+ dead-letter topic & pull subscriptions)
# - catalog.media.ingest-requested, catalog.media.processed, catalog.media.dead-letter (when enable_media_topics = true)
# Message storage policy pins persistence to var.region (asia-south1).

resource "google_pubsub_topic" "order_lifecycle_dead_letter" {
  name = "${var.topic_prefix}grocery.order.lifecycle.dead-letter"

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic" "order_lifecycle" {
  name                       = "${var.topic_prefix}grocery.order.lifecycle"
  message_retention_duration = "86400s"

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_subscription" "order_lifecycle_dead_letter" {
  name                       = "${var.topic_prefix}agents.grocery.order.lifecycle.dead-letter"
  topic                      = google_pubsub_topic.order_lifecycle_dead_letter.id
  message_retention_duration = "604800s"
  ack_deadline_seconds       = 60

  expiration_policy {
    ttl = ""
  }
}

resource "google_pubsub_subscription" "order_lifecycle" {
  name                       = "${var.topic_prefix}agents.grocery.order.lifecycle"
  topic                      = google_pubsub_topic.order_lifecycle.id
  message_retention_duration = "604800s"
  ack_deadline_seconds       = 60

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.order_lifecycle_dead_letter.id
    max_delivery_attempts = 5
  }

  expiration_policy {
    ttl = ""
  }
}

resource "google_pubsub_topic_iam_member" "pubsub_dlq_publish_order" {
  topic  = google_pubsub_topic.order_lifecycle_dead_letter.id
  role   = "roles/pubsub.publisher"
  member = local.pubsub_agent
}

resource "google_pubsub_subscription_iam_member" "pubsub_dlq_ack_order" {
  subscription = google_pubsub_subscription.order_lifecycle.id
  role         = "roles/pubsub.subscriber"
  member       = local.pubsub_agent
}

# ---- Media pipeline topics (optional when catalog-media runs in a separate project) --------------------------------

resource "google_pubsub_topic" "media_dead_letter" {
  count = var.enable_media_topics ? 1 : 0
  name  = "${var.topic_prefix}catalog.media.dead-letter"

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic" "media_ingest" {
  count                      = var.enable_media_topics ? 1 : 0
  name                       = "${var.topic_prefix}catalog.media.ingest-requested"
  message_retention_duration = "86400s"

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_topic" "media_processed" {
  count                      = var.enable_media_topics ? 1 : 0
  name                       = "${var.topic_prefix}catalog.media.processed"
  message_retention_duration = "86400s"

  message_storage_policy {
    allowed_persistence_regions = [var.region]
  }

  depends_on = [google_project_service.apis]
}

resource "google_pubsub_subscription" "media_dead_letter" {
  count                      = var.enable_media_topics ? 1 : 0
  name                       = "${var.topic_prefix}media.dead-letter"
  topic                      = google_pubsub_topic.media_dead_letter[0].id
  message_retention_duration = "604800s"
  ack_deadline_seconds       = 60

  expiration_policy {
    ttl = ""
  }
}

