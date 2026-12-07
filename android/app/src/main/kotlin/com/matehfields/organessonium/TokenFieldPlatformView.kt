package com.matehfields.organessonium

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Typeface
import android.os.Build
import android.os.PersistableBundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.textclassifier.TextClassifier
import android.widget.EditText
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class TokenFieldFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        TokenFieldPlatformView(context, messenger, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())
}

private const val TOKEN_VIEW_TYPE = "organessonium/token_input"

private class TokenFieldPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    args: Map<*, *>,
) : PlatformView {
    private val channel = MethodChannel(messenger, "$TOKEN_VIEW_TYPE/$viewId")
    private val editor = TokenEditText(context).apply {
        background = null
        setPadding(0, 0, 0, 0)
        gravity = Gravity.CENTER_VERTICAL or Gravity.START
        isSaveEnabled = false
        isFocusableInTouchMode = true
        setSingleLine()
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
        (args["color"] as? Number)?.let { setTextColor(it.toInt()) }
        (args["hintColor"] as? Number)?.let { setHintTextColor(it.toInt()) }
        hint = args["hint"] as? String
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
            setTextClassifier(TextClassifier.NO_OP)
        }
        setObscured(args["obscure"] as? Boolean ?: true)
        setText(args["text"] as? String ?: "")
        setSelection(length())
    }
    private val watcher = object : TextWatcher {
        override fun beforeTextChanged(value: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(value: CharSequence?, start: Int, before: Int, count: Int) {
            channel.invokeMethod("text", value?.toString() ?: "")
        }
        override fun afterTextChanged(value: Editable?) {}
    }

    init {
        editor.addTextChangedListener(watcher)
        editor.setOnFocusChangeListener { _, focused -> channel.invokeMethod("focus", focused) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "obscure" -> {
                    editor.setObscured(call.arguments as Boolean)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun getView(): View = editor

    override fun dispose() {
        channel.setMethodCallHandler(null)
        editor.removeTextChangedListener(watcher)
        editor.onFocusChangeListener = null
        editor.clearFocus()
    }
}

private class TokenEditText(context: Context) : EditText(context) {
    private var obscured = true

    fun setObscured(value: Boolean) {
        val start = selectionStart
        val end = selectionEnd
        obscured = value
        val actions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        imeOptions = if (value) actions or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING else actions
        inputType = InputType.TYPE_CLASS_TEXT or if (value) {
            InputType.TYPE_TEXT_VARIATION_PASSWORD
        } else {
            InputType.TYPE_TEXT_VARIATION_NORMAL or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        }
        typeface = Typeface.DEFAULT
        if (start in 0..length() && end in 0..length()) setSelection(start, end)
    }

    override fun onTextContextMenuItem(id: Int): Boolean {
        if (id != android.R.id.copy && id != android.R.id.cut) {
            return super.onTextContextMenuItem(id)
        }
        val start = minOf(selectionStart, selectionEnd)
        val end = maxOf(selectionStart, selectionEnd)
        if (obscured || start < 0 || end <= start) return false
        val value = text ?: return false
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return false
        val clip = ClipData.newPlainText("", value.subSequence(start, end))
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
        }
        clipboard.setPrimaryClip(clip)
        if (id == android.R.id.cut) value.delete(start, end)
        return true
    }
}
