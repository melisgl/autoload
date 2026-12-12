(in-package :autoload)

(defsection @basics (:title "Basics")
  (@loaddef glossary-term)
  (@autodef glossary-term)
  (@loading-systems section)
  (@conditions section)
  (@functions section)
  (@classes section)
  (@variables section)
  (@packages section))

(define-glossary-term @loaddef (:title "loaddef")
  "A loaddef is a preliminary definition that serves as a stand-in
  until the fully-realized implementation is loaded. Accessing it may
  or may not [load a system][ @loading-systems]. See
  LOADDEF-FUNCTION-P, LOADDEF-CLASS-P, LOADDEF-VARIABLE-P and
  LOADDEF-PACKAGE-P.")

(defun loaddefp (name kind)
  (ecase kind
    ((:function) (loaddef-function-p name))
    ((:class) (loaddef-class-p name))
    ((:variable) (loaddef-variable-p name))
    ((:package) (loaddef-package-p name))))

(define-glossary-term @autodef (:title "autodef")
  "An autodef (e.g. `(DEFUN/AUTO NAME ...)`) performs the job of its
  plain counterpart (DEFUN). In addition, it marks the definition (of
  NAME as a function) for @AUTOMATIC-LOADDEFS and, at the time of the
  first such autodef, it signals an AUTOLOAD-WARNING if NAME has not
  been declared as a @LOADDEF (has never been LOADDEF-FUNCTION-P). See
  DEFUN/AUTO, DEFCLASS/AUTO, DEFVAR/AUTO and DEFPACKAGE/AUTO.")

(defun autop (name kind)
  (member (state name kind) '(:auto :undeclared-auto)))

(defun mark-auto (name kind)
  (unless (autop name kind)
    (cond ((known-loaddef-p name kind)
           (setf (state name kind) :auto))
          (t
           (maybe-signal-missing-loaddef name kind)
           (setf (state name kind) :undeclared-auto)))))

(defun known-loaddef-p (name kind)
  (let ((state (state name kind)))
    (and state (not (eq state :undeclared-auto)))))


;;;; LOADDEF state database

(declaim (inline kind-to-indicator))

;;; Translate KIND to a package-internal variable, which we use as an
;;; indicator on SYMBOL-PLISTs. Package names are strings, so we use
;;; another mechanism.
(defun kind-to-indicator (kind)
  (ecase kind
    ((:function) '%autoload-function)
    ((:class) '%autoload-class)
    ((:variable) '%autoload-variable)))

;;; If deleted autoloaded packages ever became a drag, then we should
;;; consider purging them from here.
(defvar *package-states* (make-hash-table))

(defun state (name kind)
  (if (eq kind :package)
      (let ((package (ignore-errors (find-package name))))
        (when package
          (gethash package *package-states*)))
      (multiple-value-bind (name setf*) (maybe-unpack-function-name name)
        (getf (get name (kind-to-indicator kind)) setf*))))

(defun maybe-unpack-function-name (name)
  (cond ((symbolp name)
         (values name nil))
        ;; (SETF NAME) => NAME SETF.
        ((and (consp name)
              (eq (car name) 'setf)
              (consp (cdr name))
              (symbolp (cadr name))
              (null (cddr name)))
         (values (second name) (first name)))
        (t
         (error "~@<Unsupported function name ~S.~:@>" name))))

(defun (setf state) (value name kind)
  (if (eq kind :package)
      (let ((package (find-package name)))
        (when package
          (setf (gethash package *package-states*) value)))
      (multiple-value-bind (name setf*) (maybe-unpack-function-name name)
        (setf (getf (get name (kind-to-indicator kind)) setf*)
              value))))


(defsection @loading-systems (:title "Loading Systems")
  """[autoload-system-for function][docstring]""")

;;; The AUTOLOAD-SYSTEM in which the current file is being compiled or
;;; loaded
(defvar *autoload-system* nil)

(defvar *test-load-system* nil)

(defun autoload-system-for (system-name name kind)
  "Function and class @LOADDEFs trigger the loading of ASDF:SYSTEMs.
  Unlike normal ASDF dependencies (declared in :DEPENDS-ON), autoload
  dependencies (which may be declared in @AUTO-DEPENDS-ON) are allowed
  to be circular. The rules for loading are as follows.

  1. It is an AUTOLOAD-ERROR if loading is triggered during [compile
     time][clhs] or during a LOAD of either a [source file][clhs] or a
     [compiled file][clhs]. This is to prevent infinite autoload
     recursion.

  2. It is an AUTOLOAD-ERROR if the system does not [exist][
     asdf:find-system].

  3. The system is loaded under WITH-COMPILATION-UNIT :OVERRIDE T and
     WITH-STANDARD-IO-SYNTAX but with *PRINT-READABLY* NIL. Other
     non-portable measures may be taken to standardize the dynamic
     environment. Errors signalled during the load are not handled or
     resignalled by the Autoload library.

  4. It is an AUTOLOAD-ERROR if the @LOADDEF is not replaced by a
     normal definition or deleted by the loaded system, that is, when
     it remains a @LOADDEF (e.g. in terms of LOADDEF-FUNCTION-P)."
  ;; This test to prevent infinite recursion can produce false
  ;; positives. It is written this way to make things easier to test.
  ;; Maybe we can relax it a bit by requiring only that an
  ;; ASDF:COMPILE-OP or an ASDF:LOAD-OP is not being performed, but
  ;; that would also delay detecting problems in interactive
  ;; development (i.e. directly COMPILE-FILE or LOAD calls).
  (when (or *compile-file-pathname* *load-pathname*)
    (error 'autoload-error :name name :kind kind
           :system-name system-name :cause :during-compile-or-load))
  (when (and (null *test-load-system*)
             (null (asdf:find-system system-name nil)))
    (error 'autoload-error :name name :kind kind
           :system-name system-name :cause :system-not-found))
  (with-compilation-unit
      ;; Combined with :OVERRIDE T, this switches to the default policy.
      #+sbcl (:override t :policy '(optimize))
    #-sbcl (:override t)
    (with-standard-io-syntax
      (let ((*print-readably* nil)
            ;; If we are compiling or loading through ASDF, and
            ;; SYSTEM-NAME does not inherit from AUTOLOAD-SYSTEM or
            ;; has a :DEFAULT-COMPONENT-CLASS that does not inherit
            ;; from AUTOLOAD-CL-SOURCE-FILE, then prevent the current
            ;; *AUTOLOAD-SYSTEM* from leaking.
            (*autoload-system* nil))
        (without-asdf-session
          (if *test-load-system*
              (funcall *test-load-system* system-name)
              (asdf:load-system system-name))))))
  (when (loaddefp name kind)
    (error 'autoload-error :name name :kind kind
           :system-name system-name :cause :not-resolved)))

(defun check-loaddef (name kind &optional system-name)
  (when *autoload-system*
    (when system-name
      (let ((system-name (asdf:coerce-name system-name))
            (deps (system-auto-depends-on *autoload-system*)))
        (unless (find system-name deps :test #'equal)
          (signal-autoload-warning
           "~@<~S, the system to be autoloaded for ~A ~S, is ~
           not among ~S, the ~S of ~S.~:@>"
           system-name kind name deps 'system-auto-depends-on
           (asdf:component-name *autoload-system*)))))
    (maybe-gather-unresolved-loaddef name kind)))


(defsection @conditions (:title "Conditions")
  (autoload-error condition)
  (autoload-warning condition))

(define-condition autoload-warning (simple-warning)
  ()
  (:documentation "See AUTOLOAD, @AUTODEF and @AUTO-DEPENDS-ON for
  when this is signalled."))

(defun signal-autoload-warning (format-control &rest format-args)
  (warn 'autoload-warning :format-control format-control
        :format-arguments format-args))

(defvar *suppress-missing-loaddef-warnings* nil)

(defun maybe-signal-missing-loaddef (name kind)
  (unless *suppress-missing-loaddef-warnings*
    (signal-autoload-warning "~@<Missing ~S for ~S ~A ~S.~:@>"
                             '@loaddef '@autodef kind name)))

(define-condition autoload-error (error)
  ((name
    :initarg :name
    :reader autoload-error-name)
   (kind
    :initarg :kind
    :reader autoload-error-kind)
   (system-name
    :initarg :system-name
    :reader autoload-error-system-name)
   (cause
    :initarg :cause
    :initform nil
    :reader autoload-error-cause))
  (:report (lambda (condition stream)
             (let ((name (autoload-error-name condition))
                   (kind (autoload-error-kind condition))
                   (system-name (autoload-error-system-name condition))
                   (cause (autoload-error-cause condition)))
               (cond
                 ((eq cause :during-compile-or-load)
                  (format stream "~@<Attempted to load ASDF:SYSTEM ~S ~
                          for ~A ~S during ~S or ~S. See ~S.~:@>"
                          system-name kind name
                          'compile-file 'load '@loading-systems))
                 ((eq cause :system-not-found)
                  (format stream "~@<Could not find ASDF:SYSTEM ~S for ~
                          autoloaded ~A ~S. It may not be installed. ~
                          See ~S.~:@>"
                          system-name kind name 'autodeps))
                 ((eq cause :not-resolved)
                  (format stream "~@<Autoloaded ~A ~S was not ~
                          resolved by the ~S ASDF:SYSTEM.~:@>"
                          kind name system-name))
                 (t
                  (format stream "~@<Autoload failure for ~A ~S in ~
                          ASDF:SYSTEM ~S.~:@>"
                          kind name system-name))))))
  (:documentation "Signalled for some failures during @LOADING-SYSTEMS."))


(defsection @functions (:title "Functions")
  (autoload macro)
  (loaddef-function-p function)
  (defun/auto macro)
  (defgeneric/auto macro))

(defmacro autoload (name system-name &key (arglist nil arglistp) docstring)
  "_This is the @LOADDEF for @AUTODEF DEFUN/AUTO._

  Define a function stub with NAME and return NAME. The arguments are
  not evaluated. If NAME has an FDEFINITION and it is not
  LOADDEF-FUNCTION-P, then this does nothing and returns NIL.

  The stub first [loads][@loading-systems] SYSTEM-NAME, then it APPLYs
  the function NAME to the arguments originally provided to the stub.

  The stub is not defined at [compile time][clhs], which matches the
  required semantics of DEFUN. NAME is DECLAIMed with FTYPE
  [FUNCTION][type] and NOTINLINE.

  - If specified, ARGLIST is what introspective facilities should show
    for the stub (which has a simple &REST arglist in reality). For
    example, ARGLIST will be shown by @SLIME-AUTODOC and returned by
    DREF:ARGLIST if modifying this metadata is supported by the
    platform (currently only SBCL).

      If ARGLIST is a string, the effective value is read from it. If
      the read fails, an AUTOLOAD-WARNING is signalled and processing
      continues as if ARGLIST had not been provided.

  - DOCSTRING, if non-NIL, will be the stub's docstring. If NIL, then
    a generic docstring that says what system it autoloads will be
    used.

  When AUTOLOAD is macroexpanded during the compilation or loading of
  an AUTOLOAD-SYSTEM, it signals an AUTOLOAD-WARNING if SYSTEM-NAME is
  not among those declared in @AUTO-DEPENDS-ON."
  (declare (ignorable arglist))
  (check-loaddef name :function system-name)
  `(progn
     (declaim
      ;; This is mainly to prevent undefined function compiler
      ;; warnings about NAME. A normal DEFUN takes care of this at
      ;; compile time, but the DEFUN below is not a [top level
      ;; form][clhs].
      ;;
      ;; Also, this works around a CMUCL bug that results in "Function
      ;; with declared result type NIL returned" errors when the real
      ;; function definition returns.
      (ftype function ,name)
      ;; And this is needed because we are actively redefining the
      ;; function.
      (notinline ,name))
     (when (or (null (fdefinition* ',name))
               (loaddef-function-p ',name))
       (defun ,name (&rest args)
         ,(or docstring (default-stub-docstring 'autoload system-name))
         (autoload-system-for ',system-name ',name :function)
         ;; Make sure that the function redefined by ASDF:LOAD-SYSTEM
         ;; is invoked and not this stub, which could be the case
         ;; without the FDEFINITION call.
         (apply (fdefinition ',name) args))
       (after-function-autoload-definition ',name ',arglistp ',arglist)
       ',name)))

(defun default-stub-docstring (autoloader system-name)
  (let ((*package* (find-package :keyword)))
    (format nil "~S in the ~A ASDF:SYSTEM."
            autoloader (%escape-markdown system-name))))

(defun after-function-autoload-definition (name arglistp arglist)
  (declare (ignorable arglistp arglist))
  (setf (state name :function) (fdefinition* name))
  #+sbcl
  (when (and arglistp
             ;; The SETF was removed and reinstated once.
             (ignore-errors (fdefinition '(setf sb-c::%fun-lambda-list))))
    (etypecase arglist
      (cons
       (setf (sb-c::%fun-lambda-list (fdefinition* name)) arglist))
      (string
       (multiple-value-bind (sexp successp)
           (read-from-string-or-warn arglist 'autoload :arglist)
         (when successp
           (setf (sb-c::%fun-lambda-list (fdefinition* name)) sexp)))))))

(defun read-from-string-or-warn (string definer definer-arg)
  (check-type string string)
  (multiple-value-bind (sexp error)
      (ignore-errors (values (read-from-string string)))
    (cond (error
           (signal-autoload-warning "~@<~S ~S ~S could not be read: ~_~A~:@>"
                                    definer definer-arg string error)
           (values nil nil))
          (t
           (values sexp t)))))

(defun loaddef-function-p (name)
  "See if an AUTOLOAD for NAME was established, and since then it has
  not been redefined (e.g. with DEFUN/AUTO, DEFUN) or made
  FMAKUNBOUND."
  (check-type name (or symbol list))
  ;; This detects redefinitions by DEFUN too.
  (let ((fn (fdefinition* name)))
    (and fn (eq (state name :function) fn))))

;;; Even though ASDF:SYSTEM names rarely contain special Markdown
;;; characters, play nice with PAX and escape the names if
;;; MGL-PAX:ESCAPE-MARKDOWN is loaded.
(defun %escape-markdown (string)
  (let ((symbol (uiop:find-symbol* '#:escape-markdown '#:mgl-pax nil)))
    (if (and symbol (not (loaddef-function-p symbol))
             (fdefinition* symbol))
        (funcall symbol string)
        string)))

(defun unpack-name-with-definer (name &optional default-definer)
  (if (and (consp name)
           (consp (cdr name))
           (null (cddr name))
           (symbolp (first name))
           (not (eq (first name) 'setf)))
      (values (first name) (second name))
      (values default-definer name)))

(defmacro defun/auto (name lambda-list &body body)
  "_This is the @AUTODEF for the @LOADDEF AUTOLOAD._

  Like DEFUN, but also silence redefinition warnings. NAME may be of
  the form `(DEFINER NAME)`. In that case, instead of DEFUN, DEFINER
  is used to establish the underlying function binding.

  [defun/auto-info-to-loaddefs function][docstring]"
  (multiple-value-bind (definer name) (unpack-name-with-definer name 'defun)
    (maybe-record-autoload-info 'defun/auto name lambda-list
                                (find-docstring-in-body body))
    `(progn
       ;; We don't want to FMAKUNBOUND a generic function and lose its
       ;; methods.
       (when (loaddef-function-p ',name)
         ;; This prevents redefinition warnings and allows DEFINER to
         ;; be a DEFGENERIC without running into an error when trying
         ;; to redefine a DEFUN (the autoload stub).
         (fmakunbound ',name))
       ;; KLUDGE: DEFUN on some Lisps doesn't remove the function's
       ;; DOCUMENTATION if no docstring is given (which is a bug), and
       ;; we must definitely do it when redefining a loaddef that has
       ;; a potentially obsolete docstring.
       ;;
       ;; https://gitlab.com/embeddable-common-lisp/ecl/-/work_items/867
       (setf (documentation ',name 'function) nil)
       (,definer
        ,name ,lambda-list
        ;; https://gitlab.com/embeddable-common-lisp/ecl/-/work_items/866
        ,@ #-ecl body
           #+ecl (cond ((not (eq definer 'defun))
                        body)
                       ((stringp (first body))
                        body)
                       (t
                        (cons "" body))))
       (mark-auto ',name :function)
       ',name)))

(trivial-indent:define-indentation defun/auto (4 &lambda &body))

(defmacro defgeneric/auto (name lambda-list &body options)
  "A shorthand for `(` DEFUN/AUTO `(DEFGENERIC NAME) ...)`."
  `(defun/auto (defgeneric ,name) ,lambda-list ,@options))

(trivial-indent:define-indentation defgeneric/auto (4 &lambda &body))

(defun defun/auto-info-to-loaddefs
    (system-name info process-arglist process-docstring)
  "__Loaddef:__ The corresponding @LOADDEF is an AUTOLOAD form.
  EXTRACT-LOADDEFS with PROCESS-ARGLIST T installs LAMBDA-LIST as the
  ARGLIST. If PROCESS-ARGLIST is NIL, then ARGLIST will not be passed
  to AUTOLOAD."
  (destructuring-bind (name lambda-list docstring) info
    `((autoload ,name ,system-name
                ,@(when process-arglist
                    `(:arglist ,(prin1-to-string* lambda-list)))
                ,@(let ((docstring
                          ;; Prefer the current one.
                          (or (documentation name 'function)
                              docstring)))
                    (when (and process-docstring (plusp (length docstring)))
                      `(:docstring ,docstring)))))))


(defsection @classes (:title "Classes")
  (autoload-class macro)
  (loaddef-class-p function)
  (defclass/auto macro))

(defmacro autoload-class (class-name system-name &key docstring
                          (metaclass 'standard-class))
  "_This is the @LOADDEF for @AUTODEF DEFCLASS/AUTO._

  Define a dummy class with CLASS-NAME and arrange for SYSTEM-NAME to
  be [loaded][ @loading-systems] when the class or any of its
  subclasses are [instantiated][ make-instance clhs]. Returns the
  class object. The arguments are not evaluated. If CLASS-NAME
  [denotes][find-class clhs] a CLASS and it is not LOADDEF-CLASS-P,
  then it does nothing and returns NIL.

  When AUTOLOAD-CLASS is macroexpanded during the compilation or
  loading of an AUTOLOAD-SYSTEM, it signals an AUTOLOAD-WARNING if
  SYSTEM-NAME is not among those declared in @AUTO-DEPENDS-ON.

  - DOCSTRING, if non-NIL, will be the stub's docstring. If NIL, then
    a generic docstring that says what system it autoloads will be
    used.

  - METACLASS is the metaclass of the autoloaded definition. It must
    be a symbol denoting STANDARD-CLASS or a subclass of it. The dummy
    class is defined with this metaclass to make redefinition with the
    autoloaded class possible.

      Also, classes with this metaclass must be allowed to inherit
      from standard classes. In MOP terms,
      CLOSER-MOP:VALIDATE-SUPERCLASS must return true when called with
      an instance of METACLASS and an instance of STANDARD-CLASS.

  The dummy class is also defined at [compile time][clhs] to
  approximate the semantics of DEFCLASS. It has METACLASS with a
  single superclass and no slots. These are visible through
  introspection (e.g. via CLOSER-MOP:CLASS-DIRECT-SUPERCLASSES), which
  does not trigger autoloading.

  > _Note_: INITIALIZE-INSTANCE :AROUND methods specialized on a
  > subclass of CLASS-NAME may run twice in the context of the
  > MAKE-INSTANCE that triggers autoloading."
  (assert (subtypep metaclass 'standard-class))
  (check-loaddef class-name :class system-name)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (when (or (null (find-class ',class-name nil))
               (loaddef-class-p ',class-name))
       (ensure-autoload-stub ,metaclass)
       (setf (documentation ',class-name 'type) nil)
       (prog1
           (defclass ,class-name (,(stub-class-name metaclass))
             ()
             (:metaclass ,metaclass)
             (:documentation
              ,(or docstring
                   (default-stub-docstring 'autoload-class system-name))))
         (setf (get ',class-name '%autoload-system) ',system-name)
         (setf (state ',class-name :class) (find-class ',class-name))))))

(defun stub-class-name (metaclass-name)
  (assert (symbol-package metaclass-name))
  ;; This name is stable regardless of whether METACLASS-NAME is exported.
  (intern (format nil "%AUTOLOAD-STUB-~A::~A"
                  (package-name (symbol-package metaclass-name))
                  (symbol-name metaclass-name))
          'autoload))

;;; Since we cannot redefine a class with a different metaclass, the
;;; stub must be of the final definition's metaclass. So, we lazily
;;; define a stub superclass for each metaclass.
(defmacro ensure-autoload-stub (metaclass-name)
  (let ((stub-name (stub-class-name metaclass-name)))
    `(unless (find-class ',stub-name nil)
       (defclass ,stub-name () ()
         (:metaclass ,metaclass-name))
       (defmethod initialize-instance :around
           ((stub ,stub-name) &rest initargs)
         (initialize-stub-instance stub initargs #'call-next-method)))))

(defun initialize-stub-instance (stub initargs call-next-method)
  (let* ((cpl (closer-mop:class-precedence-list (class-of stub)))
         (stub-classes (remove-if-not #'loaddef-class-p cpl :key #'class-name)))
    (cond (stub-classes
           (dolist (stub-class stub-classes)
             (let* ((stub-name (class-name stub-class))
                    (system-name (get stub-name '%autoload-system)))
               (autoload-system-for system-name stub-name :class)))
           ;; Instead of CALL-NEXT-METHOD, invoke INITIALIZE-INSTANCE
           ;; again to recompute the effective methods.
           (apply #'initialize-instance stub initargs))
          (t
           ;; There are no stubs, so the :AROUND method must have been
           ;; reentered after the class was already redefined. This
           ;; happens on ECL, CLISP and ABCL.
           (funcall call-next-method)))))

(defun loaddef-class-p (name)
  "See if an AUTOLOAD-CLASS for NAME was established, and since then
  it has not been redefined (e.g. with DEFCLASS/AUTO, DEFCLASS) or
  deleted (with `(SETF (FIND-CLASS ...) NIL)`). Subclasses do not
  inherit this property."
  (let ((class (find-class name nil)))
    (when (and (typep class 'class)
               ;; It can be a different class object if there was an
               ;; intervening (SETF (FIND-CLASS ...) NIL).
               (eq (state (class-name class) :class) class))
      ;; The class object is unchanged, but it may not be the stub.
      (let ((supers (closer-mop:class-direct-superclasses class)))
        (and (= (length supers) 1)
             (eq (class-name (first supers))
                 (stub-class-name (class-name (class-of class)))))))))

(defmacro defclass/auto (name direct-superclasses direct-slots &rest options)
  "_This is the @AUTODEF for the @LOADDEF AUTOLOAD-CLASS._

  Like DEFCLASS. NAME may be of the form `(DEFINER NAME)`. In that
  case, instead of DEFCLASS, DEFINER is used to establish the
  underlying class definition.

  [defclass/auto-info-to-loaddefs function][docstring]"
  (multiple-value-bind (definer name) (unpack-name-with-definer name 'defclass)
    (maybe-record-autoload-info 'defclass/auto name
                                (find-docstring-in-body options))
    `(progn
       (when (loaddef-class-p ',name)
         (setf (documentation ',name 'type) nil))
       (,definer ,name ,direct-superclasses
                 ,direct-slots
                 ,@options)
       (mark-auto ',name :class)
       ',name)))

(defun defclass/auto-info-to-loaddefs
    (system-name info process-arglist process-docstring)
  "__Loaddef:__ The corresponding @LOADDEF is an AUTOLOAD-CLASS form.
  Note that the metaclass of the class NAME must already be defined
  when the loaddef is evaluated."
  (declare (ignore process-arglist))
  (destructuring-bind (name docstring) info
    `((autoload-class ,name ,system-name
                      ,@(let ((docstring
                                (or (documentation name 'type)
                                    docstring)))
                          (when (and process-docstring docstring)
                            `(:docstring ,docstring)))
                      ,@(let ((metaclass (class-name (class-of
                                                      (find-class name)))))
                          (unless (eq metaclass 'standard-class)
                            `(:metaclass ,metaclass)))))))


(defsection @variables (:title "Variables")
  (loaddef-variable-p function)
  (defvar/auto macro))

;;; Be wary of changing this: although not exported, it is a loaddef.
(defmacro foreshadow-defvar (var &key (init nil initp) docstring)
  (check-loaddef var :variable)
  `(progn
     (defvar ,var
       ,@(when initp
           `(,init)))
     ,@(when docstring
         `((unless (autop ',var :variable)
             (setf (documentation ',var 'variable) ,docstring))))
     (unless (state ',var :variable)
       (setf (state ',var :variable) :declared))))

(defun loaddef-variable-p (name)
  "See if a @LOADDEF [generated][ @automatic-loaddefs] from a
  DEFVAR/AUTO for NAME has been evaluated without a subsequent
  DEFVAR/AUTO for NAME."
  (eq (state name :variable) :declared))

(defmacro defvar/auto (var &optional (val nil valp) doc)
  "_This is an @AUTODEF with no public @LOADDEF. See below._

  Unlike DEFVAR, this works with the _global_ binding on Lisps that
  support it (currently Allegro, CCL, ECL, SBCL). This is to handle
  the case when a system that uses DEFVAR with a default value is
  autoloaded while that variable is locally bound:

  ```cl-transcript
  ;; Some base system only foreshadows *X*.
  (declaim (special *x*))
  (let ((*x* 1))
    ;; Imagine that the system that defines *X* is autoloaded here.
    (defvar/auto *x* 2)
    *x*)
  => 1
  ```

  [defvar/auto-info-to-loaddefs function][docstring]

  In case the global binding of VAR has been set between the
  corresponding loaddef and its first autodef, VAL is evaluated for
  side effect."
  (maybe-record-autoload-info 'defvar/auto var val valp doc)
  `(progn
     (defvar ,var)
     ;; Only evaluate VAL if necessary to mimic the semantics of
     ;; DEFVAR, and evaluate VAL for side effect if necessary.
     ,@(when valp
         `((cond ((not (symbol-globally-boundp ',var))
                  (setf (symbol-global-value ',var) ,val))
                 ((eq (state ',var :variable) :declared)
                  ,val))))
     ,@(if doc
           `((setf (documentation ',var 'variable) ,doc))
           ;; If DOC is not provided, then DEFVAR doesn't remove the
           ;; DOCUMENTATION, but we must when redefining a loaddef
           ;; that has a potentially obsolete docstring.
           `((when (loaddef-variable-p ',var)
               (setf (documentation ',var 'variable) nil))))
     (mark-auto ',var :variable)
     ',var))

(trivial-indent:define-indentation defvar/auto (4 2 2))

(defun defvar/auto-info-to-loaddefs
    (system-name info process-arglist process-docstring packages)
  "__Loaddef:__ The corresponding @LOADDEF is not public and must be
  [generated][ @automatic-loaddefs]. The generated loaddef declaims
  the variable special and maybe sets its initial value and docstring.
  If the initial value form in DEFVAR/AUTO is detected as a simple
  constant form, then it is evaluated and its value is assigned to the
  variable as in DEFVAR. Simple constant forms are strings, numbers,
  characters, keywords, constants in the CL package, and QUOTEd nested
  lists containing any of the previous or any symbol from the `CL`
  package and other packages for which loaddefs have been generated in
  the same EXTRACT-LOADDEFS call (see DEFPACKAGE/AUTO))."
  (declare (ignore system-name process-arglist))
  (destructuring-bind (name val-form val-form-p docstring) info
    `((foreshadow-defvar
       ,name
       ,@(when (and val-form-p
                    ;; If VAL-FORM has no dependencies, then
                    ;; initialize early. Alternatively, we could save
                    ;; VAL-FORM as a string and have FORESHADOW-DEFVAR
                    ;; try to read and execute it, giving up on any
                    ;; error, but that could compute the wrong value.
                    (simple-constant-form-p val-form packages))
           `(:init ,val-form))
       ,@(let ((docstring
                 (or (documentation name 'variable)
                     docstring)))
           (when (and process-docstring docstring)
             `(:docstring ,docstring)))))))


(defsection @packages (:title "Packages")
  (loaddef-package-p function)
  (defpackage/auto macro))

(defun loaddef-package-p (name)
  "See if a @LOADDEF [generated][ @automatic-loaddefs] from a
  DEFPACKAGE/AUTO for NAME has been evaluated without a subsequent
  DEFPACKAGE/AUTO for NAME, nor has the package been deleted."
  (eq (state name :package) (ignore-errors (find-package name))))

(defmacro defpackage/auto (name &rest options)
  "_This is an @AUTODEF with no public @LOADDEF. See below._

  Unlike DEFPACKAGE, if the package is already defined,
  DEFPACKAGE/AUTO extends it additively. The additivity means that
  instead of replacing the package definition or signalling errors on
  redefinition, it expands into individual package-altering operations
  such as SHADOW, USE-PACKAGE and EXPORT. This allows the package
  state to be built incrementally, but it also means that
  the `(DEFINER NAME)` syntax cannot be supported. DEFPACKAGE/AUTO is
  idempotent.

  In addition, DEFPACKAGE/AUTO deviates from DEFPACKAGE in the
  following ways.

  - The default :USE list is empty.

  - :SIZE is not supported.

  - Implementation-specific extensions such as :LOCAL-NICKNAMES are
    not supported. Use `ADD-PACKAGE-LOCAL-NICKNAME` after the
    DEFPACKAGE/AUTO.

  [generate-package-loaddefs function][docstring]

  Instead of DEFPACKAGE/AUTO, one may use, for example, DEFPACKAGE or
  UIOP:DEFINE-PACKAGE and arrange for @AUTOMATIC-LOADDEFS for the
  package by listing it in :PACKAGES of @AUTO-LOADDEFS."
  (check-defpackage-options options)
  (let ((name (string name))
        (nicknames (filter-options :nicknames options :append))
        (shadows (filter-options :shadow options :append))
        (shadowing-imports (filter-options :shadowing-import-from options
                                           :collect))
        (use (filter-options :use options :append))
        (imports (filter-options :import-from options :collect))
        (interns (filter-options :intern options :append))
        (exports (filter-options :export options :append))
        (doc (filter-options :documentation options :single)))
    (maybe-record-autoload-info 'defpackage/auto name)
    `(progn
       (eval-when (:compile-toplevel :load-toplevel :execute)
         (%ensure-package-names ,name ',(mapcar #'string nicknames))
         ,@(when shadows
             `((shadow ',(mapcar #'string shadows) ,name)))
         ,@(loop for (pkg . syms) in shadowing-imports
                 collect `(shadowing-import
                           (find-symbols-or-error ',(mapcar #'string syms)
                                                  ,(string pkg))
                           ,name))
         ,@(when use
             `((use-package ',(mapcar #'string use) ,name)))
         ,@(loop for (pkg . syms) in imports
                 collect `(import (find-symbols-or-error
                                   ',(mapcar #'string syms)
                                   ,(string pkg))
                                  ,name))
         ,@(when interns
             `((mapc (lambda (s) (intern s ,name))
                     ',(mapcar #'string interns))))
         ,@(when exports
             `((export (mapcar (lambda (s) (intern s ,name))
                               ',(mapcar #'string exports))
                       ,name)))
         (setf (documentation (find-package ,name) t) ,doc)
         (mark-auto ',name :package)
         (find-package ,name)))))

(trivial-indent:define-indentation defpackage/auto (4 2))

(defun check-defpackage-options (options)
  (loop for option in options
        unless (and (listp option)
                    (member (first option)
                            '(:nicknames :shadow :shadowing-import-from
                              :use :import-from :intern :export
                              :documentation)))
          do (error "~@<Unexpected option ~S in ~S.~:@>"
                    option 'defpackage/auto)))

(defun filter-options (name options mode)
  (ecase mode
    (:append (loop for (opt . args) in options
                   when (eq opt name)
                     append args))
    (:collect (loop for (opt . args) in options
                    when (eq opt name)
                      collect args))
    (:single (let ((matches (loop for (opt . args) in options
                                  when (eq opt name)
                                    collect (car args))))
               (when (rest matches)
                 (error "The ~S option can only occur once." name))
               (first matches)))))

(defun find-symbols-or-error (symbol-names package-name)
  (let ((package (find-package-or-error package-name)))
    (mapcar (lambda (name)
              (multiple-value-bind (symbol status) (find-symbol name package)
                (unless status
                  (error "~@<Symbol ~S not found in package ~S.~:@>"
                         name package-name))
                symbol))
            symbol-names)))

(defun generate-package-loaddefs (packages &key (process-docstring t))
  "__Loaddef:__ The corresponding @LOADDEF is not public and must be
  [generated][ @automatic-loaddefs]. As in the expansion of
  DEFPACKAGE/AUTO itself, the generated operations are additive.

  - The generated loaddef reconstructs the package states as they
    exist after all @AUTO-DEPENDS-ON systems are loaded. Thus, manual
    modifications after the DEFPACKAGE/AUTO definition (e.g. by
    additional EXPORTs) are reflected in the loaddef.

  - To handle circular dependencies, the loaddefs of all @AUTODEF
    packages and those passed in the PACKAGES argument to
    EXTRACT-LOADDEFS are generated in an interleaved manner. First,
    all packages are created, then their state is reconstructed in
    phases following [DEFPACKAGE][ clhs].

  - Any reference to non-existent packages (e.g. in :USE) or symbols
    in non-existent packages (e.g. :IMPORT-FROM) is silently skipped
    when the loaddef is evaluated."
  (let ((packages (sort (copy-seq packages) #'string< :key #'package-name))
        ;; We create the packages first, in case their :USEs are
        ;; circular. The phases follow the order specified in
        ;; [DEFPACKAGE][clhs].
        (phase-1-create nil)
        (phase-2-shadow nil)
        (phase-3-use nil)
        (phase-4-import nil)
        (phase-5-export nil))
    (dolist (pkg packages)
      (let* ((pkg-name (package-name pkg))
             (nicknames (package-nicknames pkg))
             (shadows nil)
             (shadowing-imports nil)
             (use-list (mapcar #'package-name (package-use-list pkg)))
             (imports nil)
             (exports nil))
        ;; Split PACKAGE-SHADOWING-SYMBOLS into SHADOWs and
        ;; SHADOWING-IMPORTs
        (dolist (sym (package-shadowing-symbols pkg))
          (if (or (eql (symbol-package sym) pkg)
                  ;; UNINTERNed. Maybe it was a SHADOWING-IMPORT, but
                  ;; we can't tell.
                  (null (symbol-package sym)))
              (push (symbol-name sym) shadows)
              (push (package-and-symbol-name sym) shadowing-imports)))
        ;; Do all [accessible][clhs] symbols.
        (do-symbols (sym pkg)
          (multiple-value-bind (found-sym status)
              (find-symbol (symbol-name sym) pkg)
            (when (eq found-sym sym)
              ;; [External symbol][clhs]s are to be EXPORTed.
              (when (eq status :external)
                (push (symbol-name sym) exports))
              ;; Maybe add to IMPORTS
              (when (and
                     ;; [Present][clhs]
                     (or (eq status :internal) (eq status :external))
                     ;; Not UNINTERNed
                     (symbol-package sym)
                     ;; Home package is not this package.
                     (not (eql (symbol-package sym) pkg))
                     ;; SHADOWING-IMPORTs are already recorded.
                     (not (member sym (package-shadowing-symbols pkg))))
                (push (package-and-symbol-name sym) imports)))))
        (flet ((-> (name)
                 (canonical-name name))
               (->s (names)
                 ;; REMOVE-DUPLICATES because DO-SYMBOLS may visit
                 ;; symbols that are inherited from multiple packages
                 ;; multiple times and also due to
                 ;; https://gitlab.com/embeddable-common-lisp/ecl/-/work_items/827.
                 (remove-duplicates
                  (sort (mapcar #'canonical-name names) #'string<)
                  :test #'equal))
               (->s* (package-and-name-list)
                 (remove-duplicates
                  (sort (mapcar (lambda (package-and-name)
                                  (destructuring-bind (package . name)
                                      package-and-name
                                    (cons (canonical-name package)
                                          (canonical-name name))))
                                package-and-name-list)
                        (lambda (cons1 cons2)
                          (or (string< (car cons1) (car cons2))
                              (and (string= (car cons1) (car cons2))
                                   (string< (cdr cons1) (cdr cons2))))))
                  :test #'equal)))
          (push `(ensure-package-names ,(-> pkg-name)
                                       ,(maybe-quote (->s nicknames)))
                phase-1-create)
          (let ((doc (documentation (find-package pkg-name) t)))
            (when (and doc process-docstring)
              (push `(set-package-documentation ,(-> pkg-name) ,doc)
                    phase-1-create)))
          (when shadows
            (push `(shadow* ',(->s shadows) ,(-> pkg-name)) phase-2-shadow))
          (when shadowing-imports
            (push `(shadowing-import* ',(->s* shadowing-imports)
                                      ,(-> pkg-name))
                  phase-2-shadow))
          (when use-list
            (push `(use-package* ',(->s use-list) ,(-> pkg-name))
                  phase-3-use))
          (when imports
            (push `(import* ',(->s* imports) ,(-> pkg-name))
                  phase-4-import))
          (when exports
            ;; If a USE-PACKAGE, SHADOWING-IMPORT or IMPORT was
            ;; skipped because a package was missing, then INTERN
            ;; makes the symbol present, which will cause a package
            ;; conflict in any later USE-PACKAGE, SHADOWING-IMPORT or
            ;; IMPORT that tries to make another symbol with the same
            ;; name accessible.
            (push `(export* ',(->s exports) ,(-> pkg-name))
                  phase-5-export)))))
    (when (or phase-1-create phase-2-shadow phase-3-use phase-4-import
              phase-5-export)
      `(,@(nreverse phase-1-create)
        ,@(nreverse phase-2-shadow)
        ,@(nreverse phase-3-use)
        ,@(nreverse phase-4-import)
        ,@(nreverse phase-5-export)))))

(defun maybe-quote (object)
  (if object
      `(quote ,object)
      nil))

(defun modern-mode-p ()
  #.(string= (uiop:standard-case-symbol-name "xxx") "xxx"))

(defun canonical-name (name)
  (if (and (not (modern-mode-p))
           (string= (string-upcase name) name))
      (string-downcase name)
      name))

(defun native-name (name)
  (if (and (not (modern-mode-p))
           (string= (string-downcase name) name))
      (string-upcase name)
      name))

(defun package-and-symbol-name (symbol)
  (cons (canonical-name (package-name (symbol-package symbol)))
        (canonical-name (symbol-name symbol))))

(defun existing-packages (packages)
  (remove-if-not #'find-package
                 (mapcar #'native-name (uiop:ensure-list packages))))

(defun symbols/existing (package-and-name-list)
  (let ((symbols ()))
    (dolist (entry package-and-name-list)
      (destructuring-bind (symbol-package . symbol-name) entry
        (let ((p (find-package (native-name symbol-package))))
          (when p
            (push (intern (native-name symbol-name) p)
                  symbols)))))
    (reverse symbols)))

(defun %ensure-package-names (name nicknames)
  (let ((native (native-name name))
        (native-nicks (mapcar #'native-name nicknames)))
    (if (find-package native)
        (let ((old-name (package-name (find-package native))))
          (rename-package native native
                          (remove native
                                  (union (package-nicknames native)
                                         (cons old-name native-nicks)
                                         :test #'string=)
                                  :test #'string=)))
        (make-package native :nicknames native-nicks :use ()))))

(defun %shadow* (names package)
  (shadow (mapcar #'native-name names) (native-name package)))

(defun %shadowing-import/existing (package-and-name-list package)
  (shadowing-import (symbols/existing package-and-name-list)
                    (native-name package)))

(defun %use-package/existing (packages package)
  (use-package (existing-packages packages) (native-name package)))

(defun %import/existing (package-and-name-list package)
  (import (symbols/existing package-and-name-list) (native-name package)))

(defun %intern-and-export (names package)
  (let ((package (native-name package)))
    (export (mapcar (lambda (name)
                      (intern (native-name name) package))
                    names)
            package)))

;;; These are not exported, but they are loaddefs, so treat them as
;;; public.

(defmacro ensure-package-names (name nicknames)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%ensure-package-names ,name ,nicknames)
     (setf (state ',name :package) (find-package ',name))))

(defmacro set-package-documentation (package-name doc)
  `(setf (documentation (find-package (native-name ,package-name)) t)
         ,doc))

(defmacro shadow* (names package)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%shadow* ,names ,package)))

(defmacro shadowing-import* (package-and-name-list package)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%shadowing-import/existing ,package-and-name-list ,package)))

(defmacro use-package* (packages package)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%use-package/existing ,packages ,package)))

(defmacro import* (package-and-name-list package)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%import/existing ,package-and-name-list ,package)))

(defmacro export* (names package)
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (%intern-and-export ,names ,package)))


(defmacro with-record-loaddefs-restart (form &key (test t) on-restart)
  (let ((condition (gensym "condition")))
    `(restart-case
         ,form
       (record-loaddefs ()
         :test (lambda (,condition)
                 (declare (ignore ,condition))
                 ,test)
         :report (lambda (stream)
                   (format stream "Record system loaddefs."))
         ,on-restart))))


(defsection @asdf-integration (:title "ASDF Integration")
  (autoload-system class)
  (autoload-cl-source-file class)
  (system-auto-depends-on (reader autoload-system))
  (system-auto-loaddefs (reader autoload-system))
  (autodeps function)
  (@automatic-loaddefs section))

(defclass autoload-system (asdf:system)
  ((auto-depends-on
    :initarg :auto-depends-on
    :initform nil
    :reader system-auto-depends-on
    :documentation "This is the list of the names of systems that this
     system may autoload. The names are canonicalized with
     ASDF:COERCE-NAME. It is an AUTOLOAD-WARNING if a @LOADDEF refers
     to a system not listed here. This is also used by
     EXTRACT-LOADDEFS and affects the checks performed by
     @LOADING-SYSTEMS.")
   (auto-loaddefs
    :initform nil
    :initarg :auto-loaddefs
    :reader system-auto-loaddefs
    :documentation "When non-NIL, this specifies arguments for
    @AUTOMATIC-LOADDEFS. It may be a single pathname designator or a
    list of the form

        (loaddefs-file &key (process-arglist t) (process-docstring t)
                            packages (test t))

    - `LOADDEFS-FILE` designates the pathname where [RECORD-LOADDEFS][
      function] writes the [extracted loaddefs][ extract-loaddefs].
      The pathname is relative to ASDF:SYSTEM-SOURCE-DIRECTORY of
      SYSTEM and is OPENed with :IF-EXISTS :SUPERSEDE.

    - PROCESS-ARGLIST, PROCESS-DOCSTRING and [PACKAGES][pax:argument]
      are passed on by RECORD-LOADDEFS to EXTRACT-LOADDEFS.

    - If TEST, then CHECK-LOADDEFS is run by ASDF:TEST-SYSTEM.

    Conditions signalled while ASDF is compiling or loading the file
    given have a RECORD-LOADDEFS restart.")
   ;; KLUDGE: (:DEFAULT-INITARGS :DEFAULT-COMPONENT-CLASS
   ;; 'AUTOLOAD-CL-SOURCE-FILE) doesn't work, so do it directly.
   (asdf::default-component-class :initform 'autoload-cl-source-file))
  (:documentation "Inheriting from this class in an ASDF:DEFSYSTEM
  form enables the features documented in the reader methods. Consider
  the following example.

  ```
  (asdf:defsystem \"my-system\"
    :defsystem-depends-on (\"autoload\")
    :class \"autoload:autoload-system\"
    :auto-depends-on (\"dyndep\")
    :auto-loaddefs \"loaddefs.lisp\"
    :components ((:file \"package\")
                 (:file \"loaddefs\")
                 ...))
  ```

  With the above,

  - It is an error if an AUTOLOAD refers to a system other than
    `dyndep`.

  - `(`[RECORD-LOADDEFS][function] `\"my-system\")` will update
    `loaddefs.lisp`.

  - `(ASDF:TEST-SYSTEM \"my-system\")` [checks][ check-loaddefs] that
    `loaddefs.lisp` is up-to-date.

  If the package definitions are also generated with
  [RECORD-LOADDEFS][ function] (e.g. because there is a
  DEFPACKAGE/AUTO in `dyndep` or @AUTO-LOADDEFS specifies
  :PACKAGES), then we can do without the `package.lisp` file:

  ```
  (asdf:defsystem \"my-system\"
    :defsystem-depends-on (\"autoload\")
    :class \"autoload:autoload-system\"
    :auto-depends-on (\"dyndep\")
    :auto-loaddefs (\"loaddefs.lisp\" :packages #:my-pkg)
    :components ((:file \"loaddefs\")
                 ...))
  ```"))

(defmethod shared-initialize :after ((system autoload-system) slot-names
                                     &key &allow-other-keys)
  (declare (ignore slot-names))
  (setf (slot-value system 'auto-depends-on)
        (mapcar #'asdf:coerce-name (slot-value system 'auto-depends-on)))
  #+(or clisp ecl)
  (unless (slot-value system 'asdf::default-component-class)
    (setf (slot-value system 'asdf::default-component-class)
          'autoload-cl-source-file)))


(defclass autoload-cl-source-file (asdf:cl-source-file)
  ()
  (:documentation "This is the :DEFAULT-COMPONENT-CLASS of
AUTOLOAD-SYSTEM. @ASDF-INTEGRATION relies on source files belonging to
this class. When combining autoload with another ASDF extension that
has its own ASDF:CL-SOURCE-FILE subclass, define a new class that
inherits from both, and use that as :DEFAULT-COMPONENT-CLASS."))

(defmacro with-autoload-system ((autoload-cl-source-file) &body body)
  (let ((cl-file (gensym "CL-FILE"))
        (loaddefs-file-p (gensym "LOADDEFS-FILE-P")))
    `(let* ((,cl-file ,autoload-cl-source-file)
            (*autoload-system* (asdf:component-system ,cl-file))
            (,loaddefs-file-p (loaddefs-file-p ,cl-file)))
       (loop
         (with-record-loaddefs-restart
             (return (progn ,@body))
           :test ,loaddefs-file-p
           :on-restart (record-loaddefs *autoload-system*))))))

(defun loaddefs-file-p (autoload-cl-source-file)
  (declare (type autoload-cl-source-file autoload-cl-source-file))
  (let* ((f autoload-cl-source-file)
         (f-file (asdf:component-pathname f))
         (system (asdf:component-system f))
         (loaddefs-file (ignore-errors (split-system-auto-loaddefs system)))
         (loaddefs-file (when loaddefs-file
                          (asdf:system-relative-pathname system
                                                         loaddefs-file))))
    (declare (type autoload-system system))
    (uiop:pathname-equal f-file loaddefs-file)))

(defmethod asdf:perform :around ((op asdf:compile-op)
                                 (c autoload-cl-source-file))
  (with-autoload-system (c)
    (call-next-method)))

(defmethod asdf:perform :around ((op asdf:load-op)
                                 (c autoload-cl-source-file))
  (with-autoload-system (c)
    (call-next-method)))

(defmethod asdf:perform :around ((op asdf:load-source-op)
                                 (c autoload-cl-source-file))
  (with-autoload-system (c)
    (call-next-method)))


;;; ASDF:PERFORM is designed for side effects, and we can't just
;;; return stuff normally. LIST-AUTOLOADED-OP gathers systems here.
(defvar *listed-autodeps*)

(defclass list-autoloaded-op (asdf:sideway-operation)
  ())

(defmethod asdf:operation-done-p ((op list-autoloaded-op) (c asdf:component))
  nil)

(defmethod asdf:perform ((op list-autoloaded-op) (system autoload-system))
  (dolist (s (system-auto-depends-on system))
    (pushnew s *listed-autodeps* :test #'equal)))

(defmethod asdf:perform ((op list-autoloaded-op) (system asdf:system))
  nil)

(defun autodeps (system &key (cross-autoloaded t) installer)
  "Return the list of system names that may be autoloaded by SYSTEM or
  any of its direct or indirect dependencies. This recursively visits
  systems in the dependency tree, traversing both normal (:DEPENDS-ON)
  and autoloaded (@AUTO-DEPENDS-ON) dependencies. It works even if
  SYSTEM is not an AUTOLOAD-SYSTEM.

  - CROSS-AUTOLOADED controls whether systems only reachable from
    SYSTEM via intermediate autoloaded dependencies are visited. Thus,
    if CROSS-AUTOLOADED is NIL, then the returned list is the first
    boundary of autoloaded systems.

  - If INSTALLER is non-NIL, it is called when an autoloaded system
    that is not installed (i.e. ASDF:FIND-SYSTEM fails) is visited.
    INSTALLER is passed a single argument, the name of the system to
    be installed. It may or may not install the system.

  If an autoloaded system is not installed (i.e. ASDF:FIND-SYSTEM
  fails, even after INSTALLER had a chance), then its dependencies are
  unknown and cannot be traversed. Note that autoloaded systems that
  are not installed are still visited and included in the returned
  list.

  The following example makes sure that all autoloaded dependencies
  (direct or indirect) of `my-system` are installed:

      (autodeps \"my-system\" :installer #'ql:quickload)"
  (let ((*listed-autodeps* ()))
    (without-asdf-session
      ;; This will visit all systems in the dependency tree of SYSTEM.
      (asdf:operate 'list-autoloaded-op system :force t)
      (when cross-autoloaded
        (loop with processed = ()
              for pending = (set-difference *listed-autodeps*
                                            processed :test #'equal)
              while pending
              do (dolist (s pending)
                   (when (and installer (null (asdf:find-system s nil)))
                     (funcall installer s))
                   (when (asdf:find-system s nil)
                     (asdf:operate 'list-autoloaded-op s :force t)))
                 (setq processed (append pending processed)))))
    (reverse *listed-autodeps*)))


(defsection @automatic-loaddefs (:title "Automatically Generating Loaddefs")
  (extract-loaddefs function)
  (write-loaddefs function)
  (record-loaddefs function)
  (check-loaddefs function)
  (record-loaddefs restart))

(defvar *gathering-unresolved-from-system* nil)
(defvar *gathered-unresolved-loaddefs*)

(defun maybe-gather-unresolved-loaddef (name kind)
  ;; We rely on CHECK-MANUAL-LOADDEFS having loaded the dependencies.
  ;; Thus everything should be resolved.
  (when (and *autoload-system*
             (eq *autoload-system* *gathering-unresolved-from-system*)
             (loaddefp name kind))
    ;; We are called from macros, which can be expanded multiple times.
    (pushnew `(,kind ,name) *gathered-unresolved-loaddefs*
             :test #'equal)))

(defvar *recording-from-system* nil)
(defvar *recorded-autoload-infos*)

(defun pprint-loaddef (stream list)
  ;; This indentation is stable under Emacs reindentation (e.g.
  ;; indent-region).
  (pprint-logical-block (stream list :prefix "(" :suffix ")")
    ;; The operator (e.g. AUTOLOAD or FORESHADOW-DEFVAR)
    (write (pprint-pop) :stream stream)
    (pprint-exit-if-list-exhausted)
    (pprint-newline :mandatory stream)
    ;; The name of e.g. the autoloaded function
    (write (pprint-pop) :stream stream)
    (pprint-exit-if-list-exhausted)
    ;; Print positional args (like system name) and &KEY pairs cleanly
    (loop for item = (pprint-pop)
          until (keywordp item)
          do (pprint-newline :mandatory stream)
             (write item :stream stream)
             (pprint-exit-if-list-exhausted)
          finally
             ;; Process keyword-value pairs (first key is already in ITEM).
             (loop for key = item then (pprint-pop)
                   do (pprint-newline :mandatory stream)
                      (write key :stream stream)
                      (pprint-exit-if-list-exhausted)
                      (write-char #\Space stream)
                      (pprint-newline :fill stream)
                      (write (pprint-pop) :stream stream)
                      (pprint-exit-if-list-exhausted)))))

(defparameter *loaddef-pprint-table*
  (let ((table (copy-pprint-dispatch)))
    #-clisp
    (set-pprint-dispatch
     '(cons (member autoload foreshadow-defvar autoload-class
             ensure-package-names set-package-documentation
             shadow* shadowing-import*
             use-package* import* export*))
     'pprint-loaddef 0 table)
    table))

(defmacro with-loaddefs-file-syntax (&body body)
  `(uiop:with-safe-io-syntax (:package :cl)
     (let ((*print-pretty* t)
           (*print-case* :downcase)
           (*print-right-margin* 78)
           (*print-miser-width* nil)
           (*print-pprint-dispatch* *loaddef-pprint-table*))
       ,@body)))

(defun prin1-to-string* (object)
  ;; We need to print the same string so that SORT-LOADDEFS is stable
  ;; across implementations. Note that even with *PRINT-PRETTY* NIL,
  ;; CLISP still prints (QUOTE X) as 'X. With *PRINT-PRETTY* T, there
  ;; seems to be no way to reliably prevent CCL from breaking lines
  ;; (https://github.com/Clozure/ccl/issues/554).
  (with-loaddefs-file-syntax
    (let ((*print-pretty* nil))
      (prin1-to-string object))))

(defun maybe-record-autoload-info (definer name &rest rest)
  (when (and *recording-from-system*
             ;; Do not record definitions from dependencies of
             ;; autoloaded systems.
             (eq *recording-from-system* *autoload-system*))
    ;; This is called from a macro, and macros are allowed to be
    ;; expanded multiple times.
    (pushnew (list* (asdf:component-name *autoload-system*) definer name rest)
             *recorded-autoload-infos*
             :test (lambda (new entry)
                     (declare (ignore new))
                     (and (eq (second entry) definer)
                          (equal (third entry) name))))))

(defun extract-loaddefs (system &key (process-arglist t) (process-docstring t)
                         packages)
  "List the @LOADDEF forms of the @AUTODEF definitions in
  @AUTO-DEPENDS-ON of SYSTEM.

  There is rarely a need to call this function directly, as
  [RECORD-LOADDEFS][ function] and CHECK-LOADDEFS provide
  @ASDF-INTEGRATION.

  > _Note_: This is an expensive operation, as it loads or reloads the
  > direct dependencies listed in :AUTO-DEPENDS-ON one by one with
  > ASDF:LOAD-SYSTEM :FORCE T to find the @AUTODEFs. As a side-effect,
  > this can later cause spurious recompilation of systems that depend
  > on the force-loaded systems.

  See the individual @AUTODEFs for descriptions of the generated
  loaddefs.

  - If PROCESS-DOCSTRING, then the docstrings extracted from @AUTODEF
    definitions will be associated with the definition.

  Note that if a definition is not made with an @AUTODEF, then
  EXTRACT-LOADDEFS will not detect it. For such functions, @LOADDEFs
  must be written manually."
  (let* ((infos (without-asdf-session
                  (mapcan #'extract-autoload-infos
                          (system-auto-depends-on (asdf:find-system system)))))
         (package-infos (remove 'defpackage/auto infos
                                :test-not #'eq :key #'second))
         (other-infos (remove 'defpackage/auto infos
                              :test #'eq :key #'second))
         (package-names (union (mapcar #'third package-infos)
                               (uiop:ensure-list packages)
                               :test #'equal))
         (packages (remove-duplicates
                    (mapcar #'find-package-or-error package-names))))
    (append
     (generate-package-loaddefs packages :process-docstring process-docstring)
     (sort-loaddefs (mapcan (lambda (info)
                              (info-to-loaddefs info process-arglist
                                                process-docstring
                                                packages))
                            other-infos)))))

(defun sort-loaddefs (loaddefs)
  ;; FIXME: We should do some lexicographical tree sort instead of
  ;; fighting the printer differences between the Lisp
  ;; implementations.
  (mapcar #'car
          (sort (mapcar (lambda (loaddef)
                          (cons loaddef (prin1-to-string* loaddef)))
                        loaddefs)
                #'string< :key #'cdr)))

(defun write-loaddefs (loaddefs stream)
  "Write LOADDEFS to STREAM so they can be LOADed or included in an
  ASDF:DEFSYSTEM."
  (with-loaddefs-file-syntax
    (format stream "~S~%~%" `(in-package :cl))
    (format stream "~{~S~%~^~%~}" loaddefs)))

(defun read-loaddefs-file (pathname)
  (with-loaddefs-file-syntax
    (uiop:read-file-forms pathname)))

(defun extract-autoload-infos (system)
  (let* ((system (asdf:find-system system))
         (*recording-from-system* system)
         (*recorded-autoload-infos* ())
         (asdf:*compile-file-warnings-behaviour* :ignore)
         (asdf:*compile-file-failure-behaviour* :ignore))
    (with-compilation-unit (:override t)
      (asdf:load-system system :force t))
    (reverse *recorded-autoload-infos*)))

(defun info-to-loaddefs (info process-arglist process-docstring packages)
  (let ((system-name (pop info))
        (definer (pop info)))
    (ecase definer
      ((defun/auto)
       (defun/auto-info-to-loaddefs system-name info
         process-arglist process-docstring))
      ((defclass/auto)
       (defclass/auto-info-to-loaddefs system-name info
         process-arglist process-docstring))
      ((defvar/auto)
       (defvar/auto-info-to-loaddefs system-name info
         process-arglist process-docstring packages)))))

(defun record-loaddefs (system)
  "EXTRACT-LOADDEFS from SYSTEM and WRITE-LOADDEFS. The arguments of
  these functions are taken from SYSTEM's @AUTO-LOADDEFS.

  As EXTRACT-LOADDEFS loads the direct autoloaded dependencies,
  compiler warnings (e.g. about undefined specials and functions) may
  occur that go away once the generated loaddefs are in place. The
  easiest way to trigger this is to call RECORD-LOADDEFS before these
  dependencies have been loaded. In this case, temporarily emptying
  the loaddefs file and fixing these warnings is recommended.

  RECORD-LOADDEFS may also be used as a [condition handler][clhs], in
  which case it invokes the RECORD-LOADDEFS restart."
  (when (or (null system) (typep system 'condition))
    (invoke-restart 'record-loaddefs)
    (return-from record-loaddefs))
  (let ((system (asdf:find-system system)))
    (check-type system autoload-system)
    (multiple-value-bind (pathname args) (split-system-auto-loaddefs system)
      (let ((pathname (asdf:system-relative-pathname system pathname))
            #+clisp (custom:*reopen-open-file* nil))
        (with-file-superseded (stream pathname)
          (with-loaddefs-file-syntax
            (format stream ";;;; This file was emptied by~%~
                            ;;;;~%~
                            ;;;;   ~S~%~
                            ;;;;~%~
                            ;;;; Recording is ongoing or has failed. ~
                                 Do not edit.~%~%"
                    `(record-loaddefs ,(asdf:component-name system)))))
        (with-file-superseded (stream pathname)
          (with-loaddefs-file-syntax
            (format stream ";;;; This file was generated by~%~
                            ;;;;~%~
                            ;;;;   ~S~%~
                            ;;;;~%~
                            ;;;; Do not edit.~%~%"
                    `(record-loaddefs ,(asdf:component-name system))))
          (let ((*suppress-missing-loaddef-warnings* t))
            (write-loaddefs (apply #'extract-loaddefs system args)
                            stream)))))))

(defun split-system-auto-loaddefs (system)
  (let ((args (uiop:ensure-list (system-auto-loaddefs system))))
    (handler-case
        (destructuring-bind (pathname &key (process-arglist t)
                             (process-docstring t) packages (test t))
            args
          (check-type pathname (or string pathname))
          (values pathname `(:process-arglist ,process-arglist
                             :process-docstring ,process-docstring
                             :packages ,packages)
                  test))
      ((and error (not type-error)) ()
        (error "~@<~S, the ~S of ~S, is not of the form ~S.~:@>"
               args :auto-loaddefs (asdf:component-name system)
               '(pathname &key (process-arglist t) (process-docstring t)
                 packages (test t)))))))

(defun system-test-loaddefs-p (system)
  (and (system-auto-loaddefs system)
       (nth-value 2 (split-system-auto-loaddefs system))))

(defun check-loaddefs (system &key (errorp t))
  "In the AUTOLOAD-SYSTEM SYSTEM, check that both recorded and manual
  autoload declarations are correct.

  - If @AUTO-LOADDEFS is specified, check that the file generated by
    [RECORD-LOADDEFS][ function] is up-to-date.

  - Check that all manual (non-generated) @LOADDEFs in SYSTEM are
    resolved (e.g. no longer LOADDEF-FUNCTION-P) by loading
    @AUTO-DEPENDS-ON.

  If ERRORP, then signal an error if a check fails or the loaddefs
  file cannot be read. If @AUTO-LOADDEFS is specified, then the
  RECORD-LOADDEFS restart is provided.

  If ERRORP is NIL, then instead of signalling an error, return NIL.

  This function is called automatically by ASDF:TEST-OP on an
  AUTOLOAD-SYSTEM method if @AUTO-LOADDEFS has :TEST T."
  (let ((system (asdf:find-system system)))
    (check-type system autoload-system)
    (flet ((fail (provide-restart-p control &rest args)
             (if errorp
                 (with-record-loaddefs-restart
                     (progn
                       (cerror "Return NIL."
                               "~@<In system ~S, ~?~:@>"
                               (asdf:component-name system)
                               control args)
                       (return-from check-loaddefs nil))
                   :test (and provide-restart-p
                              (system-auto-loaddefs system))
                   :on-restart (progn
                                 (record-loaddefs system)
                                 (return-from check-loaddefs
                                   (check-loaddefs system :errorp errorp))))
                 (return-from check-loaddefs nil))))
      (check-recorded-loaddefs system #'fail)
      (check-manual-loaddefs system #'fail)
      t)))

(defun check-recorded-loaddefs (system fail)
  (when (system-auto-loaddefs system)
    (multiple-value-bind (pathname extract-args)
        (split-system-auto-loaddefs system)
      (let ((pathname (asdf:system-relative-pathname system pathname)))
        (unless (uiop:file-exists-p pathname)
          (funcall fail t "~A file ~S is missing." :auto-loaddefs pathname))
        (let ((recorded-forms
                (handler-case
                    (read-loaddefs-file pathname)
                  (error (e)
                    (funcall fail t "reading file ~S failed with ~A."
                             pathname e))))
              (current-forms (apply #'extract-loaddefs system extract-args)))
          (let ((expected '(in-package :cl)))
            (unless (equal (pop recorded-forms) expected)
              (funcall fail t "the expected ~S form is not found."
                       expected)))
          (loop for recorded-form in recorded-forms
                for current-form in current-forms
                do (unless (equal recorded-form current-form)
                     (funcall fail t "recorded and current loaddefs differ.~%~
                              Recorded form:~%  ~S~%~%Current form:~%  ~S"
                              recorded-form current-form)))
          (unless (= (length recorded-forms) (length current-forms))
            (funcall fail t
                     "number of recorded (~S) and current loaddefs (~S) differ."
                     (length recorded-forms) (length current-forms))))))))

;;; Since this is called only if CHECK-LOADDEFS succeeds, any
;;; unresolved autoload must be manual.
(defun check-manual-loaddefs (system fail)
  (without-asdf-session
    (map nil #'asdf:load-system (system-auto-depends-on system))
    (let ((unresolved (unresolved-loaddefs system)))
      (when unresolved
        (funcall fail nil
                 "the following manual loaddefs are unresolved: ~_~S."
                 unresolved)))))

(defun unresolved-loaddefs (system)
  (let ((*gathering-unresolved-from-system* system)
        (*gathered-unresolved-loaddefs* ())
        (asdf:*compile-file-warnings-behaviour* :ignore)
        (asdf:*compile-file-failure-behaviour* :ignore))
    (with-compilation-unit (:override t)
      (asdf:load-system system :force t))
    *gathered-unresolved-loaddefs*))

(defmethod asdf:perform ((op asdf:test-op) (system autoload-system))
  (when (system-test-loaddefs-p system)
    (format t "~&Checking loaddefs ...~%")
    (if (let ((*standard-output* (make-broadcast-stream)))
          (check-loaddefs system))
        (format t "~&Loaddefs are up-to-date.~%")
        (format t "~&Loaddefs left stale.~%"))))
