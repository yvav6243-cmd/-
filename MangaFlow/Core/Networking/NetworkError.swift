import Foundation

enum NetworkError: LocalizedError, Equatable {
    case invalidURL
    case noConnection
    case timeout
    case rateLimited(retryAfterSeconds: Int?)
    case httpError(statusCode: Int, message: String?)
    case decodingFailed(String)
    case emptyResponse
    case contentUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Некорректный адрес запрашиваемого ресурса."
        case .noConnection:
            return "Нет подключения к интернету. Сохранённая библиотека и импортированные главы остаются доступны офлайн."
        case .timeout:
            return "Превышено время ожидания ответа от сервера. Попробуйте ещё раз."
        case .rateLimited(let seconds):
            if let seconds, seconds > 0 {
                return "Превышен лимит запросов к API. Повторите попытку через \(seconds) сек."
            }
            return "Слишком много запросов. Подождите пару секунд и повторите."
        case .httpError(let statusCode, let message):
            if let message, !message.isEmpty {
                return "Ошибка сервера (\(statusCode)): \(message)"
            }
            return "Сервер вернул код ошибки HTTP \(statusCode)."
        case .decodingFailed(let detail):
            return "Не удалось обработать данные от источника (\(detail))."
        case .emptyResponse:
            return "Сервер вернул пустой ответ."
        case .contentUnavailable(let reason):
            return reason
        }
    }

    var isOfflineError: Bool {
        if case .noConnection = self { return true }
        return false
    }
}
