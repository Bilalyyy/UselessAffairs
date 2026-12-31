struct RegisterPagination: Encodable, Sendable {
    let label: String
    let number: Int
    let pageCount: Int
    let newer: String?
    let older: String?

    init?(
        label: String, number: Int, pageCount: Int, through: Int?,
        link: (_ page: Int, _ through: Int) -> String
    ) {
        guard pageCount > 1, let through else { return nil }
        self.label = label
        self.number = number
        self.pageCount = pageCount
        newer = number > 1 ? link(number - 1, through) : nil
        older = number < pageCount ? link(number + 1, through) : nil
    }
}
