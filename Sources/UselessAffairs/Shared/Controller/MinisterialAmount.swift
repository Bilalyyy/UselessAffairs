import Foundation

func ministerialAmount(_ amount: Int) -> String {
    "M$ " + amount.formatted(.number.locale(Locale(identifier: "en_US")))
}
