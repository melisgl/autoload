(cl:in-package :autoload-test)

(deftest test-autoload-defaults ()
  (let ((loadedp (and (not (loaddef-function-p 'pax:escape-markdown))
                      (ignore-errors (fdefinition 'pax:escape-markdown)))))
    ;; KLUDGE: Some Lisps don't immediately associate the arglist and
    ;; docstring with the definition.
    (with-compilation-unit (:override t)
      #-ecl
      (progn (fmakunbound 'xyz) (autoload xyz "*xyz"))
      ;; KLUDGE: Some Lisps don't immediately associate the arglist and
      ;; docstring with the definition.
      #+ecl
      (eval '(progn (fmakunbound 'xyz) (autoload xyz "*xyz"))))
    (is (equal (dref:arglist #'xyz) '(&rest autoload::args)))
    (is (equal
         (dref:docstring #'xyz)
         (let ((*package* (find-package :keyword)))
           (if loadedp
               (format nil "~S in the \\*xyz ASDF:SYSTEM." 'autoload)
               (format nil "~S in the *xyz ASDF:SYSTEM." 'autoload)))))))

(deftest test-defun-state ()
  (fmakunbound 'test-fun)
  (setf (autoload::state 'test-fun :function) nil)
  (signals (autoload-warning :handler #'muffle-warning)
    (eval '(defun/auto test-fun (x) "doc" x)))
  (is (eq (autoload::state 'test-fun :function) :undeclared-auto))
  (let ((dref (dref:dref 'test-fun 'function)))
    #-ccl
    (is (equal (dref:arglist dref) '(x)))
    (is (equal (dref:docstring dref) "doc"))
    (eval '(autoload test-fun "xxx" :arglist '(y) :docstring "early"))
    (is (eq (autoload::state 'test-fun :function) :undeclared-auto))
    #-ccl
    (is (equal (dref:arglist dref) '(x)))
    (is (equal (dref:docstring dref) "doc"))))

(deftest test-defun-doc ()
  (with-test ("doc removed")
    (fmakunbound 'test-fun)
    (setf (autoload::state 'test-fun :function) nil)
    (autoload test-fun "x" :docstring "doc")
    (is (equal (documentation 'test-fun 'function) "doc"))
    (defun/auto test-fun ()
      t)
    ;; Should really be NIL, but let's allow for "", which is what the
    ;; ECL kludge puts there.
    (is (zerop (length (documentation 'test-fun 'function))))
    (defun/auto test-fun ()
      "new doc"
      t)
    (is (equal (documentation 'test-fun 'function) "new doc")))
  (with-test ("doc changed")
    (fmakunbound 'test-fun)
    (setf (autoload::state 'test-fun :function) nil)
    (autoload test-fun "x" :docstring "doc")
    (is (equal (documentation 'test-fun 'function) "doc"))
    (defun/auto test-fun ()
      "new doc"
      t)
    (is (equal (documentation 'test-fun 'function) "new doc"))
    (defun/auto test-fun ()
      t)
    (is (zerop (length (documentation 'test-fun 'function))))))

(deftest test-defvar-state ()
  (makunbound '*test-var*)
  (setf (autoload::state '*test-var* :variable) nil)
  (signals (autoload-warning :handler #'muffle-warning)
    (eval '(autoload:defvar/auto *test-var* 1 "doc")))
  (let ((dref (dref:dref '*test-var* 'variable)))
    (is (equal (dref:docstring dref) "doc"))
    (is (eq (autoload::state '*test-var* :variable) :undeclared-auto))
    (eval '(autoload::foreshadow-defvar *test-var*
            :docstring "doc"))
    (is (equal (dref:docstring dref) "doc"))
    (is (eq (autoload::state '*test-var* :variable) :undeclared-auto))))

(deftest test-defvar-doc ()
  (with-test ("doc removed")
    (makunbound '*test-var*)
    (setf (autoload::state '*test-var* :variable) nil)
    (autoload::foreshadow-defvar *test-var* :docstring "doc")
    (is (equal (documentation '*test-var* 'variable) "doc"))
    (defvar/auto *test-var* 1)
    (is (null (documentation '*test-var* 'variable)))
    (defvar/auto *test-var* 1 "new doc")
    (is (equal (documentation '*test-var* 'variable) "new doc")))
  (with-test ("doc changed")
    (makunbound '*test-var*)
    (setf (autoload::state '*test-var* :variable) nil)
    (autoload::foreshadow-defvar *test-var* :docstring "doc")
    (is (equal (documentation '*test-var* 'variable) "doc"))
    (defvar/auto *test-var* 1 "new doc")
    (is (equal (documentation '*test-var* 'variable) "new doc"))
    (defvar/auto *test-var* 1)
    (is (equal (documentation '*test-var* 'variable) "new doc"))))

(defvar *defvar-init-evaluatedp*)

(deftest test-defvar-init ()
  (makunbound '*test-var*)
  (setf (autoload::state '*test-var* :variable) nil)
  (eval '(autoload::foreshadow-defvar *test-var*))
  (is (eq (autoload::state '*test-var* :variable) :declared))
  (set '*test-var* 1)
  (let ((*defvar-init-evaluatedp* nil))
    (eval '(defvar/auto *test-var* (setq *defvar-init-evaluatedp* t)))
    (is (eq (autoload::state '*test-var* :variable) :auto))
    (is (eql (symbol-value '*test-var*) 1))
    (is *defvar-init-evaluatedp*)))

(deftest test-defpackage/auto-rename ()
  (unwind-protect
       (progn
         (signals (autoload-warning :pred "Missing" :handler #'muffle-warning)
           (eval '(defpackage/auto :%xxx (:nicknames :%yyy))))
         (eval '(defpackage/auto :%yyy (:nicknames :%zzz)))
         (is (equal (package-name :%xxx) (string :%yyy)))
         (is (try:same-set-p (package-nicknames :%yyy)
                             (list (string :%xxx) (string :%zzz))
                             :test #'equal)))
    (ignore-errors (delete-package '#:%xxx))
    (ignore-errors (delete-package '#:%yyy))))

(deftest test-defpackage-doc ()
  (unwind-protect
       (progn
         (handler-bind ((autoload-warning #'muffle-warning))
           (defpackage/auto #:%xxx (:documentation "doc")))
         (is (equal (documentation (find-package '#:%xxx) t) "doc"))
         (defpackage/auto #:%xxx (:documentation "new doc"))
         (is (equal (documentation (find-package '#:%xxx) t) "new doc"))
         (defpackage/auto #:%xxx)
         (is (equal (documentation (find-package '#:%xxx) t) "new doc"))
         (defpackage/auto #:%xxx
           (:documentation nil))
         (is (null (documentation (find-package '#:%xxx) t))))
    (ignore-errors (delete-package '#:%xxx))))

(deftest test-autoload-during-compile-or-load ()
  (let ((*compile-file-pathname* #P"xxx"))
    (signals (autoload-error)
      (funcall (autoload xxx "xxx"))))
  (let ((*load-pathname* #P"xxx"))
    (signals (autoload-error)
      (funcall (autoload xxx "xxx")))))


(defun empty-file (pathname)
  (autoload::with-file-superseded (stream pathname)
    (declare (ignorable stream))))

(defun asdf-force-load (system)
  ;; This avoids redefinition warnings.
  #-abcl
  (with-compilation-unit (:override t)
    (asdf:load-system system :force t))
  #+abcl
  (asdf:load-system system :force t))

(defmacro with-test-systems (&body body)
  `(unwind-protect
        (autoload::without-asdf-session
          (let ((asdf:*compile-file-warnings-behaviour* :ignore)
                (asdf:*compile-file-failure-behaviour* :ignore))
            (load (asdf:system-relative-pathname
                   "autoload-test" "test/simple-test/%simple-test.system"))
            (load (asdf:system-relative-pathname
                   "autoload-test" "test/package-test/%package-test.system"))
            (load (asdf:system-relative-pathname
                   "autoload-test" "test/test-system/%test-system.system")))
          ,@body)
     (ignore-errors (uiop:delete-package* :%simple-test))
     (ignore-errors (uiop:delete-package* :%package-test))
     (ignore-errors (uiop:delete-package* :%aaa))
     (ignore-errors (uiop:delete-package* :%3rd-party))
     (ignore-errors (uiop:delete-package* :%test-system))
     (asdf:clear-system "%simple-test")
     (asdf:clear-system "%simple-test/full")
     (asdf:clear-system "%package-test")
     (asdf:clear-system "%package-test/full")
     (asdf:clear-system "%test-system")
     (asdf:clear-system "%test-system/full")
     (asdf:clear-system "%installer-test")
     (asdf:clear-system "%not-installed-1")
     (asdf:clear-system "%not-installed-2")))

(defmacro with-test-class (&body body)
  `(unwind-protect
        (progn
          (delete-test-classes)
          ,@body)
     (delete-test-classes)))

(defun delete-test-classes ()
  (handler-bind ((warning #'muffle-warning))
    (ignore-errors (setf (find-class 'test-class) nil))
    (ignore-errors (setf (find-class 'test-subclass) nil))))

(define-symbol-macro foo
    (read-from-string "%simple-test::foo"))

(define-symbol-macro *var/no-value*
    (read-from-string "%simple-test::*var/no-value*"))

(define-symbol-macro *var/simple-value*
    (read-from-string "%simple-test::*var/simple-value*"))

(define-symbol-macro *var/complex-value*
    (read-from-string "%simple-test::*var/complex-value*"))

(define-symbol-macro xxx
    (read-from-string "%simple-test::xxx"))

(define-symbol-macro setf-xxx
    (read-from-string "(cl:setf %simple-test::xxx)"))

(define-symbol-macro foo-gf
    (read-from-string "%simple-test::foo-gf"))

(define-symbol-macro missing-fn
    (read-from-string "%simple-test::missing-fn"))

(define-symbol-macro missing-system
    (read-from-string "%simple-test::missing-system"))

(defun system-not-found-error-p (c)
  (eq (autoload::autoload-error-cause c) :system-not-found))

(defun not-resolved-error-p (c)
  (eq (autoload::autoload-error-cause c) :not-resolved))


(deftest test-simple ()
  (let ((dir (asdf:system-relative-pathname
              "autoload-test" "test/simple-test/")))
    ;; KLUDGE: ECL runs into evaluator errors with
    ;; ASDF:LOAD-SOURCE-OP.
    (dolist (load-source-p '(#-ecl t nil))
      (with-test ((format nil "load-source-p ~S" load-source-p))
        (labels
            ((test-file (file)
               (merge-pathnames file dir))
             (missing-system-condition-p (condition)
               (search "\"%missing\", the system to be autoloaded"
                       (try::%describe-condition-for-matching condition)))
             (unreadable-arglist-condition-p (condition)
               (let ((s (try::%describe-condition-for-matching condition)))
                 (and (search "3rd-party::z" s)
                      (search "could not be read" s))))
             (unexpected-condition-p (condition)
               (and (not (missing-system-condition-p condition))
                    (not (unreadable-arglist-condition-p condition))))
             (%load-simple-test ()
               (let ((*error-output* (make-broadcast-stream)))
                 (if load-source-p
                     (asdf:operate 'asdf:load-source-op "%simple-test")
                     (asdf-force-load "%simple-test"))))
             (load-simple-test (&optional empty-loaddefs-file-p)
               (declare (ignorable empty-loaddefs-file-p))
               (signals-not (autoload-warning :pred #'unexpected-condition-p
                             :handler #'muffle-warning)
                 ;; CCC [handle][clhs]s warnings in COMPILE-FILE.
                 #-ccl
                 (signals (autoload-warning :pred #'missing-system-condition-p
                           :handler #'muffle-warning)
                   (if empty-loaddefs-file-p
                       (%load-simple-test)
                       ;; Some Lisps let compile-time warnings through
                       ;; but handle load-time ones.
                       #-(or abcl clisp cmucl ecl)
                       (signals (autoload-warning
                                 :pred #'unreadable-arglist-condition-p
                                 :handler #'muffle-warning)
                         (%load-simple-test))
                       #+(or abcl clisp cmucl ecl)
                       (%load-simple-test)))
                 #+ccl
                 (%load-simple-test))))
          (with-test ("RECORD-LOADDEFS")
            (with-test-systems
              (empty-file (test-file "loaddefs.lisp"))
              (load-simple-test t)
              ;; RECORD-LOADDEFS should handle this missing file.
              (uiop:delete-file-if-exists (test-file "loaddefs.lisp"))
              (if (not load-source-p)
                  ;; This tests
                  ;; AUTOLOAD::*SUPPRESS-HAS-NOT-BEEN-DECLARED-WARNINGS*.
                  (signals-not (autoload-warning :handler #'muffle-warning)
                    (record-loaddefs "%simple-test"))
                  ;; KLUDGE: For some reason, this loads the base
                  ;; system, which emits a warning for
                  ;; %MISSING-SYSTEM.
                  (handler-bind ((autoload-warning #'muffle-warning))
                    (record-loaddefs "%simple-test")))
              (with-failure-expected (#+clisp t #-clisp nil)
                (let ((*package* (find-package :autoload-test)))
                  (is (null (mismatch%
                             (uiop:read-file-forms
                              (test-file "loaddefs.lisp"))
                             (uiop:read-file-forms
                              (test-file "expected-loaddefs.lisp"))
                             :test #'equal)))))))
          (with-test ("variables and simple DEFUN")
            (with-test-systems
              (load-simple-test)
              (is (not (loaddef-function-p 'non-existent)))
              ;; *VAR/NO-VALUE*
              (is (loaddef-variable-p *var/no-value*))
              (is (not (boundp *var/no-value*)))
              (is (equal (documentation *var/no-value* 'variable)
                         "*var/no-value* docstring"))
              ;; *VAR/SIMPLE-VALUE*
              (is (loaddef-variable-p *var/simple-value*))
              (is (and (boundp *var/simple-value*)
                       (equal (symbol-value *var/simple-value*)
                              '("xxx" 7 :key nil t))))
              (is (equal (documentation *var/simple-value* 'variable)
                         (format nil "*var/simple-value*~%docstring")))
              ;; *VAR/COMPLEX-VALUE*
              (is (loaddef-variable-p *var/complex-value*))
              (is (not (boundp *var/complex-value*)))
              (is (null (documentation *var/complex-value* 'variable)))
              ;; FOO
              (is (loaddef-function-p foo))
              #+sbcl
              (is (equal (dref:arglist (dref:dref foo 'function))
                         (read-from-string "(%simple-test::x)")))
              (is (equal (documentation foo 'function) "foo docstring"))
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (is (equal (funcall foo 'secret) 'secret))
              (is (asdf:component-loaded-p "%simple-test/full"))
              (is (not (loaddef-function-p foo)))))
          (with-test ("traced stub")
            (with-test-systems
              (load-simple-test)
              (is (loaddef-function-p foo))
              ;; CMUCL sometimes fails with a type error somewhere in the
              ;; tracing machinery.
              #-(or clisp cmucl)
              (eval `(trace ,foo))
              #+clisp
              (let ((*trace-output* (make-broadcast-stream))
                    (*standard-output* (make-broadcast-stream))
                    (*error-output* (make-broadcast-stream)))
                (eval `(trace ,foo)))
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (let ((*trace-output* (make-broadcast-stream)))
                (is (equal (funcall foo 'secret) 'secret)))
              (is (asdf:component-loaded-p "%simple-test/full"))
              (is (not (loaddef-function-p foo)))))
          (with-test ("GLOBAL-SYMBOL-VALUE")
            (with-test-systems
              (load-simple-test)
              (progv (list *var/simple-value*) '(:local)
                (is (eq (symbol-value *var/simple-value*) :local))
                (is (equal (funcall foo 'secret) 'secret))
                (is (eq (symbol-value *var/simple-value*) :local)))
              (is (equal (symbol-value *var/simple-value*)
                         '("xxx" 7 :key nil t)))))
          (with-test ("DEFUN (SETF XXX)")
            (with-test-systems
              (load-simple-test)
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (is (loaddef-function-p setf-xxx))
              (is (eq (eval (read-from-string
                             "(cl:setf (%simple-test::xxx)
                                   'autoload-test::secret)"))
                      'secret))
              (is (asdf:component-loaded-p "%simple-test/full"))
              (is (not (loaddef-function-p setf-xxx)))))
          (with-test ("DEFGENERIC")
            (with-test-systems
              (load-simple-test)
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (is (loaddef-function-p foo-gf))
              (is (eq (funcall foo-gf 7) 8))
              (is (asdf:component-loaded-p "%simple-test/full"))
              (is (not (loaddef-function-p foo-gf)))))
          (with-test ("AUTOLOAD missing system")
            (with-test-systems
              (load-simple-test)
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (is (loaddef-function-p missing-system))
              (signals (autoload-error :pred #'system-not-found-error-p)
                (funcall missing-system))
              (is (loaddef-function-p missing-system))))
          (with-test ("AUTOLOAD not redefined")
            (with-test-systems
              (load-simple-test)
              (is (not (asdf:component-loaded-p "%simple-test/full")))
              (is (loaddef-function-p missing-fn))
              (signals (autoload-error :pred #'not-resolved-error-p)
                (funcall missing-fn))
              (is (asdf:component-loaded-p "%simple-test/full"))
              (is (loaddef-function-p missing-fn))))
          (with-test-systems
            (load-simple-test)
            (let ((*package* (find-package '#:%simple-test)))
              (with-test ("(DEFINER NAME) syntax for DEFUN/AUTO")
                (is (read-from-string "(equal (test-custom-fun 42)
                                            '(my-defun-ran 42))")))
              (with-test ("(DEFINER NAME) syntax for DEFCLASS/AUTO")
                (is (read-from-string
                     "(eq (slot-value (make-instance 'test-custom-class)
                                    'custom-slot)
                        'my-defclass-ran)")))
              (with-test ("(DEFINER NAME) syntax for DEFVAR/AUTO")
                (is (read-from-string
                     "(equal *test-custom-var* '(my-defvar-ran 99))"))))))))))

(deftest test-package ()
  (let ((dir (asdf:system-relative-pathname "autoload-test"
                                            "test/package-test/")))
    (flet ((test-file (file)
             (merge-pathnames file dir)))
      (with-test-systems
        (uiop:delete-file-if-exists (test-file "loaddefs.lisp"))
        (signals-not (autoload-warning :handler nil)
          (record-loaddefs "%package-test"))
        (let ((*package* (find-package :autoload-test)))
          (is (null (try:mismatch% (uiop:read-file-forms
                                    (test-file "loaddefs.lisp"))
                                   (uiop:read-file-forms
                                    (test-file "expected-loaddefs.lisp"))
                                   :test #'equal))))
        (asdf-force-load "%package-test"))
      (dolist (compilep '(t nil))
        (with-test-systems
          (if compilep
              (load (compile-file (test-file "loaddefs.lisp")))
              (load (test-file "loaddefs.lisp")))
          (let ((pkg (find-package :%package-test))
                (%aaa (find-package :%aaa)))
            ;; Ensure packages were created
            (is (not (null pkg)))
            (is (not (null %aaa)))
            ;; Check nicknames
            (is (subsetp (list (string '#:%ptest) (string '#:%ptest-alt))
                         (package-nicknames pkg) :test #'string=))
            ;; Check circular use-list
            (is (member (find-package :cl) (package-use-list pkg)))
            (is (member %aaa (package-use-list pkg)))
            (is (member pkg (package-use-list %aaa)))
            ;; Check shadows (including the uninterned GHOST-SHADOW)
            (let ((shadows (mapcar #'symbol-name
                                   (package-shadowing-symbols pkg))))
              (is (member (string '#:cons) shadows :test #'string=))
              (is (member (string '#:ghost-shadow) shadows :test #'string=)))
            ;; Check documentation
            (is (equal (documentation pkg t) "%PACKAGE-TEST docstring"))
            ;; Check exports and missing dependencies. %3rd-party isn't
            ;; loaded yet, so PLAIN-IMPORT-TARGET and SHADOW-TARGET are
            ;; gracefully interned in %PACKAGE-TEST rather than
            ;; imported.
            (is (null (find-package :%3rd-party)))
            (is (match-values (uiop:find-symbol* '#:plain-import-target pkg nil)
                  (eq (symbol-package *) pkg)
                  (eq * :external)))
            (is (match-values (uiop:find-symbol* '#:foo pkg nil)
                  (eq (symbol-package *) pkg)
                  (eq * :external)))
            ;; Check the transitive export on %AAA
            (is (match-values (uiop:find-symbol* '#:missing %aaa nil)
                  (eq (symbol-package *) %aaa)
                  (eq * :external)))
            ;; Check forward imports between co-defined packages. This
            ;; fails if EXISTING-SYMBOLS relies on FIND-SYMBOL instead
            ;; of INTERN, causing phase 4 to silently drop the import,
            ;; leaving the symbol with an :INHERITED status instead of
            ;; :INTERNAL.
            (is (match-values (uiop:find-symbol* '#:forward-import-target
                                                 pkg nil)
                  (eq (symbol-package *) %aaa)
                  (eq * :internal)))))))))

(deftest test-test-system ()
  (let ((dir (asdf:system-relative-pathname
              "autoload-test" "test/test-system/")))
    (labels
        ((test-file (file)
           (merge-pathnames file dir))
         (write-manual (bar-p)
           (autoload::with-file-superseded
               (stream (test-file "manual-loaddefs.lisp"))
             (when bar-p
               (format stream "(autoload:autoload %test-system::bar ~
                       \"%test-system/full\")"))))
         (write-full (foo-p *foo*-p bar-p)
           (autoload::with-file-superseded (stream (test-file "full.lisp"))
             (when foo-p
               (write-line "(autoload:defun/auto %test-system::foo ())"
                           stream))
             (when *foo*-p
               (write-line "(autoload:defvar/auto %test-system::*foo*)"
                           stream))
             (when bar-p
               (format stream "(cl:fmakunbound '%test-system::bar)~%~
                       (cl:defun %test-system::bar ())~%")))))
      (with-test ("sunshine")
        (with-test-systems
          (empty-file (test-file "loaddefs.lisp"))
          (write-manual nil)
          (write-full t t nil)
          (record-loaddefs "%test-system")
          (is (check-loaddefs "%test-system" :errorp nil))))
      (with-test ("unresolved function autoload")
        (with-test-systems
          (write-manual nil)
          (write-full nil t nil)
          ;; Compile-time warnings are handled by the compiler on some
          ;; Lisps.
          (signals-not (autoload-warning)
            ;; KLUDGE: ASDF uses FILE-WRITE-DATE to decide whether the
            ;; fasl is stale. FILE-WRITE-DATE has a resolution of one
            ;; second. Since we have compiled and overwritten
            ;; full.lisp in quick succession, force loading.
            (asdf-force-load "%test-system/full"))
          ;; Test the CONTINUE restart.
          (let ((n-continues 0))
            (signals (error :pred "differ"
                      :handler (lambda (condition)
                                 (when (= (incf n-continues) 1)
                                   (continue condition))))
              (is (not (check-loaddefs "%test-system")))))
          ;; Test the RECORD-LOADDEFS restart.
          (let ((n-handles 0))
            (signals (error :pred "differ"
                      :handler (lambda (condition)
                                 (when (= (incf n-handles) 1)
                                   (record-loaddefs condition))))
              (is (check-loaddefs "%test-system"))))))
      (with-test ("unresolved variable autoload")
        (with-test-systems
          (write-manual nil)
          (write-full t nil nil)
          (signals (autoload-warning :pred "Missing" :handler #'muffle-warning)
            (asdf-force-load "%test-system/full"))
          ;; Test the CONTINUE restart.
          (let ((n-continues 0))
            (signals (error :pred "differ"
                      :handler (lambda (condition)
                                 (when (= (incf n-continues) 1)
                                   (continue condition))))
              (is (not (check-loaddefs "%test-system")))))
          ;; Test the RECORD-LOADDEFS restart.
          (let ((n-handles 0))
            (signals (error :pred "differ"
                      :handler (lambda (condition)
                                 (when (= (incf n-handles) 1)
                                   (record-loaddefs condition))))
              (is (check-loaddefs "%test-system"))))))
      (with-test ("resolved manual function autoload")
        (with-test-systems
          (write-manual t)
          (write-full t t t)
          (asdf-force-load "%test-system")
          (signals (autoload-warning :pred "Missing" :handler #'muffle-warning)
            (asdf-force-load "%test-system/full"))
          (record-loaddefs "%test-system")
          (is (check-loaddefs "%test-system"))))
      (with-test ("unresolved manual function autoload")
        (with-test-systems
          (write-manual t)
          (write-full t t nil)
          (asdf-force-load "%test-system")
          (asdf-force-load "%test-system/full")
          (record-loaddefs "%test-system")
          ;; Test the CONTINUE restart.
          (with-test ("CONTINUE")
            (let ((n-continues 0))
              (signals (error :pred "manual"
                        :handler (lambda (condition)
                                   (when (= (incf n-continues) 1)
                                     (continue condition))))
                (is (not (check-loaddefs "%test-system"))))))
          (with-test ("ASDF:TEST-SYSTEM")
            (let ((n-continues 0))
              (signals (error :pred "manual"
                        :handler (lambda (condition)
                                   (when (= (incf n-continues) 1)
                                     (continue condition))))
                (let ((*standard-output* (make-broadcast-stream)))
                  (asdf:test-system "%test-system")))))
          ;; Test that there is no RECORD-LOADDEFS restart.
          (signals (error :pred "manual"
                    :handler (lambda (condition)
                               (is (null (find-restart
                                          'record-loaddefs
                                          condition)))
                               (continue condition)))
            (is (not (check-loaddefs "%test-system"))))))
      (with-test ("compile error in loaddefs")
        (with-test-systems
          (write-manual t)
          (write-full t t t)
          (autoload::with-file-superseded (stream (test-file "loaddefs.lisp"))
            (format stream "yyy:xxx"))
          (signals (error :handler #'record-loaddefs)
            (let ((*standard-output* (make-broadcast-stream))
                  (*error-output* (make-broadcast-stream)))
              (asdf-force-load "%test-system"))))))))


(deftest test-autoload-class ()
  (test-autoload-class-triggers)
  (test-autoload-class-subclassing)
  (test-autoload-class-reentrancy)
  (test-autoload-class-not-resolved)
  (test-autoload-class-interactive-failure-recovery)
  (test-autoload-class-metaclass)
  (test-autoload-class-doc))

(deftest test-autoload-class-triggers ()
  (with-test-class
    (eval '(autoload-class test-class "non-existent"))
    (check-direct-accessors (find-class 'test-class) nil)
    (eval '(defclass/auto test-class () ()))
    (is (eq (autoload::state 'test-class :class) :auto))
    (is (not (loaddef-class-p 'test-class)))))

(defun check-direct-accessors (class subclassp)
  (signals-not (autoload-error)
    (is (endp (closer-mop:class-direct-slots class)))
    (if subclassp
        (closer-mop:class-direct-superclasses class)
        (is (= (length (closer-mop:class-direct-superclasses class)) 1)))
    (is (endp (closer-mop:class-direct-subclasses class)))
    (is (endp (closer-mop:class-direct-default-initargs class)))
    (fmakunbound 'test-class-gf)
    (eval '(defgeneric test-class-gf (x)
            (:method ((x test-class))
              x))))
  (is (loaddef-class-p 'test-class))
  (signals (autoload-error :pred #'system-not-found-error-p)
    (make-instance 'test-class))
  (signals-not (error)
    (closer-mop:finalize-inheritance class))
  (is (loaddef-class-p 'test-class)))

(deftest test-autoload-class-subclassing ()
  (with-test-class
    (eval '(autoload-class test-class "non-existent"))
    (defclass test-subclass (test-class) ())
    (check-direct-accessors (find-class 'test-subclass) t)
    (eval '(defclass/auto test-class () ()))
    (is (eq (autoload::state 'test-class :class) :auto))
    (is (not (loaddef-class-p 'test-class)))))

(deftest test-autoload-class-reentrancy ()
  (with-test-class
    (eval '(autoload-class test-class "xxx"))
    (let ((autoload::*test-load-system*
            (lambda (system-name)
              (is (equal system-name "xxx"))
              (eval '(defclass/auto test-class () ()))
              (make-instance 'test-class))))
      (let ((instance (make-instance 'test-class)))
        (is (eval `(typep ,instance 'test-class)))
        (is (eq (autoload::state 'test-class :class) :auto))))))

(deftest test-autoload-class-not-resolved ()
  (with-test-class
    (eval '(autoload-class test-class "xxx"))
    (let ((autoload::*test-load-system*
            (lambda (system-name)
              (is (equal system-name "xxx")))))
      (signals (autoload-error :pred #'not-resolved-error-p)
        (make-instance 'test-class)))))

(deftest test-autoload-class-interactive-failure-recovery ()
  (with-test-class
    (eval '(autoload-class test-class "xxx"))
    (let ((*standard-output* (make-broadcast-stream))
          (*error-output* (make-broadcast-stream))
          (autoload::*test-load-system*
            (lambda (system-name)
              (is (equal system-name "xxx"))
              (error "CoMpILe ErRoR"))))
      (signals (error :pred "CoMpILe ErRoR")
        (make-instance 'test-class))
      (loaddef-class-p 'test-class))))

(defclass meta (standard-class)
  ())

(defmethod closer-mop:validate-superclass
    ((class meta) (superclass standard-class))
  t)

(deftest test-autoload-class-metaclass ()
  (with-test-class
    (eval '(autoload-class test-class "non-existent" :metaclass meta))
    (check-direct-accessors (find-class 'test-class) nil)))

(deftest test-autoload-class-doc ()
  (with-test-class
    ;; KLUDGE: CLISP's DEFCLASS defines the class even not at the top
    ;; level, as in
    ;;
    ;; (defun bar ()
    ;;   (defclass some-never-called-class () ()))
    ;; (find-class 'some-never-called-class)
    ;; ==> #1=#<STANDARD-CLASS SOME-NEVER-CALLED-CLASS>
    (eval '(autoload-class test-class "x" :docstring "doc"))
    (loaddef-class-p 'test-class)
    (is (equal (documentation 'test-class 'type) "doc"))
    (defclass/auto test-class () ())
    (is (null (documentation 'test-class 'type)))
    (defclass/auto test-class () ()
      (:documentation "new doc"))
    (is (equal (documentation 'test-class 'type) "new doc"))))


(deftest test-autodeps ()
  (with-test-systems
    (asdf:defsystem "%installer-test"
      :class "autoload:autoload-system"
      :auto-depends-on ("%not-installed-1"))
    (is (equal (autodeps "%installer-test" :cross-autoloaded nil)
               '("%not-installed-1")))
    (let* ((installed ())
           (systems
             (autodeps
              "%installer-test"
              :installer
              (lambda (system-name)
                (cond ((string= system-name "%not-installed-1")
                       (eval '(asdf:defsystem "%not-installed-1"
                               :class "autoload:autoload-system"
                               :auto-depends-on ("%not-installed-2"))))
                      ((string= system-name "%not-installed-2")
                       (eval '(asdf:defsystem "%not-installed-2"
                               :class "autoload:autoload-system"))))
                (push system-name installed)))))
      (is (equal systems '("%not-installed-1" "%not-installed-2")))
      (is (equal (reverse installed)
                 '("%not-installed-1" "%not-installed-2"))))))


(deftest test-all ()
  (test-autoload-defaults)
  (test-defun-state)
  (test-defun-doc)
  (test-defvar-state)
  (test-defvar-doc)
  (test-defvar-init)
  (test-defpackage/auto-rename)
  (test-defpackage-doc)
  (test-autoload-during-compile-or-load)
  (let ((*compile-verbose* nil))
    (test-simple)
    (test-package)
    (test-test-system))
  (test-autoload-class)
  (test-autodeps))

(defun test (&key (debug nil) (print 'leaf) (describe *describe*))
  (with-compilation-unit (:override t)
    ;; Bind *PACKAGE* so that names of tests printed have package
    ;; names, and M-. works on them in Slime.
    (let ((*package* (find-package :common-lisp))
          (*print-duration* nil)
          (*print-compactly* t)
          (*print-parent* nil)
          (*defer-describe* t))
      (warn-on-tests-not-run ((find-package :autoload-test))
        (print (try 'test-all :debug debug :print print
                    :describe describe))))))
