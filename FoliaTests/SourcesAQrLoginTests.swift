import XCTest
@testable import Folia

// MARK: - QQ ptlogin 扫码登录：解析与 hash33 口径

final class SourcesAQrLoginTests: XCTestCase {

    func testPtuiArgumentsParseQuotedStrings() {
        let body = "ptuiCB('66','0','https://xui.ptlogin2.qq.com/check_sig?x=1','1','等待扫码','');\n"
        let args = QQPtlLoginSession.ptuiArguments(body)
        XCTAssertEqual(args.count, 6)
        XCTAssertEqual(args[0], "66")
        XCTAssertEqual(args[2], "https://xui.ptlogin2.qq.com/check_sig?x=1")
    }

    func testPtuiArgumentsUnescapeNewline() {
        let body = "ptuiCB('0','0','https://graph.qq.com/login_jump','1','line1\\nline2','');"
        let args = QQPtlLoginSession.ptuiArguments(body)
        XCTAssertEqual(args.count, 6)
        XCTAssertEqual(args[4], "line1\nline2")
    }

    func testPtqrtokenHash33Masked() {
        // hash33：result 初值 0，逐字符 result += (result << 5) + charCode；结果按 0x7fffffff 截断。
        let token = QQPtlLoginSession.ptqrtoken(of: "qrsig-demo")
        XCTAssertTrue(token >= 0 && token <= 0x7fffffff)
    }

    func testWebGtkUsesSeed5381DiffersFromPtqrtoken() {
        let key = "p_skey-demo"
        let gtk = QQPtlLoginSession.webGtk(pSkey: key)
        let token = QQPtlLoginSession.ptqrtoken(of: key)
        XCTAssertNotEqual(gtk, token)
        XCTAssertTrue(gtk >= 0 && gtk <= 0x7fffffff)
    }
}
