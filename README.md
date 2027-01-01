This codebase runs https://benyehuda.org -- the Project Ben-Yehuda digital library of works in Hebrew.

We make little effort to make the code general, but if you're looking to do something similar (e.g. a digital library in Yiddish), maybe you can adapt some of our code.

NOTE for Copilot: Copilot should ignore this file and follow instructions in .github/copilot-instructions.md

You can browse a visualization of the data model [here](https://liambx.com/erd/p/github.com/projectbenyehuda/bybe/blob/master/db/schema.rb).

Development environment setup
-----------------------------

To set up a development environment, ensure you have a modern docker compose setup (e.g. run ```sudo apt-get install docker-compose-v2``` on Debian-like systems) and inside docker/bybe_dev run ```docker compose up -d``` to get started. See the README file in that folder for more.

For GitHub Copilot Workspace environments, see [.github/COPILOT_WORKSPACE_SETUP.md](.github/COPILOT_WORKSPACE_SETUP.md).

External (i.e. hosting system) dependencies
-------------------------------------------

* Pandoc 3.x for converting to markdown and generating ebooks and other formats. (previous versions skip SmartTag tags in DOCX files, causing random letters to disappear in certain DOCXes with extraneous mark-up.
* chromium for PDF generation
* ElasticSearch for search
* YAZ and libyaz-dev for the 'zoom' gem for the bibliographic workshop
* watir and selenium for scraping other catalogue systems
* libpcap-dev for net-dns2
* libvips-dev for ActiveStorage image variants
* libmysqlclient-dev for mysql2
* solid_queue for scheduled jobs (https://github.com/rails/solid_queue)
* memcached for caching
* libzim-dev and zim-tools for the offline (ZIM) edition, see below

Offline (ZIM) edition
---------------------

`ZimExportJob` packs all public domain texts into a ZIM file, for offline reading in e.g. [Kiwix](https://kiwix.org), and
publishes it on S3 every two months (see `config/recurring.yml`). To produce such a file locally:
```shell
make -C ext/zim_shim   # once; needs libzim-dev. Without it, zimwriterfs (package zim-tools) is used
bundle exec rake "zim:export[/tmp/benyehuda.zim]"
```
A text is included only if it is marked public domain and so is every authority credited on it. `rake zim:held_back`
lists the texts that fail only the latter condition, as CSV. `rake zim:publish` exports and publishes right away.

Linters
-------
Since 2024 we've included some linters in project, namely:
- [rubocop](https://github.com/rubocop/rubocop)
- [haml_lint](https://github.com/sds/haml-lint)

### Some quick rubocop tips
Most simple command:
```shell
rubocop
```
Will check whole project. In most cases it is not required. Also it will produce tons of warnings, as many parts of
codebase does not follow style guidelines.

In most cases you may want to check single file:
```shell
rubocop <Path to file>
```

Another useful feature is rubocop's autocorrection. In some cases rubocop can try to fix style violations on its own.

There is "safe" autocorrection which should be OK in most cases:
```shell
rubocop -a <Path to file>
```

And more risky version of it, which can fix more issues, but known to produce errors more often:
```shell
rubocop -A <Path to file>
```

In any case you should be careful with autocorrection and always check result of autocorrection before commiting it 
to git.

### Pronto

To run linters only on those parts of projects, affected by your PR you can use 
[pronto](https://github.com/prontolabs/pronto) tool. For example following command:
```shell
pronto run -c origin/master
```
will run linters only on lines of code which were changed compared to `origin/master` branch. Our CI pipeline uses
this approach for all PRs.

NOTE: to run pronto tool you need to run `bundle install` first.

License
-------

The code is available for re-use under the GNU Affero General Public License http://www.gnu.org/licenses/agpl-3.0.html

Running specs in parallel
-------------------------
`bin/parallel_rspec` splits the specs between several processes (4 by default), each with its own database (`bybe_test`, `bybe_test2`, ...) and Elasticsearch index prefix.

```bash
bin/parallel_rspec --setup                                  # once: create the databases
bin/parallel_rspec spec/requests spec/services              # or no arguments for the whole suite
PARALLEL_TEST_PROCESSORS=6 bin/parallel_rspec spec/models   # run --setup with the same number first
```

If you override `DATABASE_URL` in `.env.test.local`, end it with `${TEST_ENV_NUMBER}` as `.env.test` does. Failed examples are listed in `tmp/parallel_failing_specs.log`. Use this script rather than the gem's own `rake parallel:*` tasks, which can pick up the development database.
