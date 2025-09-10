all:
	@mkdir -p /home/emsen/data/wordpress
	@mkdir -p /home/emsen/data/mysql
	@docker-compose -f srcs/docker-compose.yml up -d --build

.PHONY = down
down:
	@docker-compose -f srcs/docker-compose.yml down

.PHONY = clean
clean:
	@docker-compose -f srcs/docker-compose.yml down -v --remove-orphans
	@docker rmi -f $$(docker images -q)

.PHONY = re
re: clean all
