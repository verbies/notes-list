import UIKit
import WebKit
import ObjectiveC

extension WKWebView {
    /// Hides the bar WebKit shows above the keyboard (previous / next / Done).
    /// The return key on the keyboard handles closing it instead.
    func hideKeyboardAccessoryBar() {
        guard let content = scrollView.subviews.first(where: {
            String(describing: type(of: $0)).hasPrefix("WKContent")
        }), let baseClass = object_getClass(content) else { return }

        let name = "\(NSStringFromClass(baseClass))_NoAccessoryBar"
        var subclass: AnyClass? = NSClassFromString(name)
        if subclass == nil, let made = objc_allocateClassPair(baseClass, name, 0) {
            let noBar: @convention(block) (AnyObject) -> UIView? = { _ in nil }
            class_addMethod(made,
                            #selector(getter: UIResponder.inputAccessoryView),
                            imp_implementationWithBlock(noBar),
                            "@@:")
            objc_registerClassPair(made)
            subclass = made
        }
        if let subclass { object_setClass(content, subclass) }
    }
}
