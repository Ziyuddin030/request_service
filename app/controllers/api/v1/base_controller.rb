module Api
  module V1
    class BaseController < ApplicationController
      rescue_from AsyncRequests::Errors::DuplicateIdempotencyKeyError do |e|
        render json: { error: "duplicate_idempotency_key", message: e.message }, status: :conflict
      end

      rescue_from AsyncRequests::Errors::InflightDedupeRaceError do |e|
        render json: { error: "conflict", message: e.message }, status: :conflict
      end

      rescue_from AsyncRequests::Errors::NotFoundError do |e|
        render json: { error: "not_found", message: e.message }, status: :not_found
      end

      rescue_from ActionController::ParameterMissing do |e|
        render json: bad_request_payload([ e.message ]), status: :bad_request
      end

      rescue_from ActionDispatch::Http::Parameters::ParseError do
        render json: bad_request_payload([ "Invalid JSON payload" ]), status: :bad_request
      end

      rescue_from ActiveRecord::RecordNotFound do |e|
        render json: { error: "not_found", message: e.message }, status: :not_found
      end

      rescue_from ActiveRecord::RecordInvalid do |e|
        render json: bad_request_payload(e.record.errors.full_messages), status: :bad_request
      end

      rescue_from StandardError do |e|
        Rails.logger.error(e.full_message)
        render json: api_error_json(e), status: api_error_status(e)
      end

      private

      def api_error_json(exception)
        case exception
        when AsyncRequests::Errors::DuplicateIdempotencyKeyError
          { error: "duplicate_idempotency_key", message: exception.message }
        when AsyncRequests::Errors::NotFoundError
          { error: "not_found", message: exception.message }
        when ActionController::ParameterMissing
          bad_request_payload([ exception.message ])
        when ActionDispatch::Http::Parameters::ParseError
          bad_request_payload([ "Invalid JSON payload" ])
        when ActiveRecord::RecordNotFound
          { error: "not_found", message: exception.message }
        when ActiveRecord::RecordInvalid
          bad_request_payload(exception.record.errors.full_messages)
        when AsyncRequests::Errors::InflightDedupeRaceError
          { error: "conflict", message: exception.message }
        else
          { error: "internal_server_error", message: "Request processing failed" }
        end
      end

      def api_error_status(exception)
        case exception
        when AsyncRequests::Errors::DuplicateIdempotencyKeyError
          :conflict
        when AsyncRequests::Errors::NotFoundError
          :not_found
        when ActionController::ParameterMissing
          :bad_request
        when ActionDispatch::Http::Parameters::ParseError
          :bad_request
        when ActiveRecord::RecordNotFound
          :not_found
        when ActiveRecord::RecordInvalid
          :bad_request
        when AsyncRequests::Errors::InflightDedupeRaceError
          :conflict
        else
          :internal_server_error
        end
      end

      def bad_request_payload(full_messages)
        msgs = Array(full_messages)
        {
          error: "bad_request",
          message: msgs.join("; "),
          details: msgs
        }
      end
    end
  end
end
